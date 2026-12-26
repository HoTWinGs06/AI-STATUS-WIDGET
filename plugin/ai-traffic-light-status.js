// ai-traffic-light-status.js
// OpenCode V2 server plugin for the AI Traffic Light desktop widget.
//
// It listens to OpenCode's real event stream, derives one aggregated state
// (working / waiting / ready), and serves it as newline-delimited JSON over a
// user-only Unix socket. The widget connects as a client and never polls
// OpenCode directly.
//
// One instance per OpenCode location can be loaded by the server. A small
// atomic Unix-socket leader election makes sure only one instance serves the
// widget; the others stay warm and take over if the leader disappears.

import { Plugin } from "@opencode/plugin";
import net from "node:net";
import fs from "node:fs";
import path from "node:path";
import os from "node:os";
import crypto from "node:crypto";

const PROTOCOL_VERSION = 1;
const PLUGIN_VERSION = "1.0.0";
const DEFAULT_READY_MESSAGE = "Ready for your next prompt.";
const MAX_MESSAGE_LENGTH = 96;

const WORKING_EVENTS = new Map([
  ["session.inbox.delivered", "Starting task..."],
  ["session.inbox.enqueued", "Starting task..."],
  ["session.execution.started", "Starting task..."],
  ["session.step.started", "Thinking..."],
  ["session.step.first-token", "Generating response..."],
  ["session.step.streamed", "Generating response..."],
  ["session.step.ended", "Thinking..."],
  ["session.step.failed", "Handling error..."],
  ["session.text.started", "Generating response..."],
  ["session.text.ended", "Generating response..."],
  ["session.reasoning.started", "Thinking..."],
  ["session.reasoning.ended", "Thinking..."],
  ["session.shell.ended", "Thinking..."],
  ["session.tool.success", "Thinking..."],
  ["session.tool.failed", "Handling tool error..."],
  ["session.tool.durable", "Running tool..."],
  ["session.tool.input.ended", "Running tool..."],
  ["session.compaction.started", "Compacting conversation..."],
  ["session.compaction.ended", "Thinking..."],
  ["session.compaction.failed", "Handling error..."],
  ["session.skill.activated", "Applying skill..."],
  ["session.synthetic", "Thinking..."],
]);

// High-frequency delta events: they keep a session alive/working, but must not
// repaint the status message or flood the socket. publish() only broadcasts
// when the derived snapshot actually changes.
const DELTA_EVENTS = new Map([
  ["session.text.delta", "Generating response..."],
  ["session.reasoning.delta", "Thinking..."],
  ["session.compaction.delta", "Compacting conversation..."],
  ["session.tool.input.delta", "Preparing tool call..."],
]);

function defaultSocketPath() {
  const override = process.env.AI_TRAFFIC_LIGHT_SOCKET;
  if (override) return override;
  const runtime = process.env.XDG_RUNTIME_DIR
    || path.join(os.tmpdir(), `ai-traffic-light-${typeof process.getuid === "function" ? process.getuid() : "user"}`);
  return path.join(runtime, "ai-traffic-light", "status.sock");
}

function clip(value, max = MAX_MESSAGE_LENGTH) {
  const text = String(value ?? "")
    .replace(/[\u0000-\u001f\u007f]+/g, " ")
    .replace(/\s+/g, " ")
    .trim();
  if (!text) return "";
  return text.length > max ? `${text.slice(0, max - 1).trimEnd()}…` : text;
}

function listFrom(result) {
  if (Array.isArray(result)) return result;
  if (Array.isArray(result?.data)) return result.data;
  if (Array.isArray(result?.items)) return result.items;
  return [];
}

function createBridge(ctx) {
  const sockPath = defaultSocketPath();
  const boot = crypto.randomBytes(6).toString("hex");
  const appVersion = String(ctx?.app?.version ?? "");

  // All mutable state is scoped to this plugin instance. Several instances
  // (one per OpenCode location) can live in the same process.
  const sessions = new Map();
  const permissions = new Map();
  const forms = new Map();
  const settledPermissions = new Set();
  const settledForms = new Set();
  const clients = new Set();

  let touchCounter = 0;
  let seq = 0;
  let lastKey = "";
  let current = null;
  let lastReadyMessage = DEFAULT_READY_MESSAGE;

  let closed = false;
  let leader = false;
  let server = null;
  let retryTimer = null;
  let probing = false;
  let exitHook = null;
  const controller = new AbortController();

  const nextTouch = () => ++touchCounter;

  // ---------------------------------------------------------------- state ---

  function ensureSession(sessionID) {
    const id = typeof sessionID === "string" && sessionID ? sessionID : "unknown";
    let session = sessions.get(id);
    if (!session) {
      session = { id, status: "working", message: "Working...", touch: nextTouch(), tools: new Map() };
      sessions.set(id, session);
    }
    return session;
  }

  function markWorking(sessionID, message, opts = {}) {
    if (typeof sessionID !== "string" || !sessionID) return;
    let session = sessions.get(sessionID);
    if (!session) {
      session = { id: sessionID, status: "working", message: message || "Working...", touch: nextTouch(), tools: new Map() };
      sessions.set(sessionID, session);
      return;
    }
    const changed = session.status !== "working" || (message && session.message !== message);
    session.status = "working";
    if (message) session.message = message;
    if (changed || opts.touch) session.touch = nextTouch();
  }

  function markReady(sessionID, message) {
    if (message) lastReadyMessage = clip(message, MAX_MESSAGE_LENGTH) || DEFAULT_READY_MESSAGE;
    if (typeof sessionID === "string" && sessionID) sessions.delete(sessionID);
  }

  function dropSession(sessionID) {
    if (typeof sessionID !== "string" || !sessionID) return;
    sessions.delete(sessionID);
    for (const [key, item] of permissions) {
      if (item.sessionID === sessionID) {
        permissions.delete(key);
        settledPermissions.add(key);
      }
    }
    for (const [id, item] of forms) {
      if (item.sessionID === sessionID) {
        forms.delete(id);
        settledForms.add(id);
      }
    }
  }

  function addPermission(request, seeded = false) {
    if (!request || typeof request !== "object") return;
    const id = String(request.id ?? "");
    const sessionID = String(request.sessionID ?? "");
    if (!id || !sessionID) return;
    const key = `${sessionID}\u0000${id}`;
    if (settledPermissions.has(key) || permissions.has(key)) return;
    permissions.set(key, {
      kind: "permission",
      key,
      id,
      sessionID,
      action: clip(request.action, 40) || "action",
      touch: nextTouch(),
    });
    const session = ensureSession(sessionID);
    if (seeded && session.status !== "working") {
      session.status = "working";
      session.message = "Waiting for permission...";
    }
  }

  function addForm(form, seeded = false) {
    if (!form || typeof form !== "object") return;
    const id = String(form.id ?? "");
    const sessionID = String(form.sessionID ?? "");
    if (!id || !sessionID) return;
    if (settledForms.has(id) || forms.has(id)) return;
    forms.set(id, {
      kind: "form",
      id,
      sessionID,
      title: clip(form.title, 52) || "question",
      touch: nextTouch(),
    });
    const session = ensureSession(sessionID);
    if (seeded && session.status !== "working") {
      session.status = "working";
      session.message = "Waiting for an answer...";
    }
  }

  function buildSnapshot() {
    const pending = [...permissions.values(), ...forms.values()].sort((a, b) => b.touch - a.touch);
    const waitingSessions = new Set(pending.map((item) => item.sessionID));

    let state;
    let message;
    if (pending.length > 0) {
      const top = pending[0];
      state = "waiting";
      message = top.kind === "permission"
        ? `Permission required: ${top.action}`
        : `Answer required: ${top.title}`;
    } else if (sessions.size > 0) {
      let top = null;
      for (const session of sessions.values()) {
        if (!top || session.touch > top.touch) top = session;
      }
      state = "working";
      message = top?.message || "Working...";
    } else {
      state = "ready";
      message = lastReadyMessage;
    }

    let workingSessions = 0;
    for (const session of sessions.values()) {
      if (!waitingSessions.has(session.id)) workingSessions += 1;
    }
    // A pending prompt always keeps its session present in the session map.
    const waitingCount = waitingSessions.size;
    const total = Math.max(sessions.size, waitingCount);

    return {
      v: PROTOCOL_VERSION,
      type: "snapshot",
      boot,
      seq: 0,
      ts: Date.now(),
      state,
      message: clip(message, MAX_MESSAGE_LENGTH) || DEFAULT_READY_MESSAGE,
      sessions: { total, working: workingSessions, waiting: waitingCount },
      pending: { permissions: permissions.size, forms: forms.size },
      appVersion,
      pluginVersion: PLUGIN_VERSION,
    };
  }

  function line(snapshot) {
    return `${JSON.stringify(snapshot)}\n`;
  }

  function broadcast(snapshot) {
    if (!snapshot) return;
    const payload = line(snapshot);
    for (const socket of clients) {
      try {
        if (!socket.destroyed) socket.write(payload);
      } catch {
        // socket cleanup happens through its close/error handlers
      }
    }
  }

  function publish(force = false) {
    const next = buildSnapshot();
    const key = JSON.stringify([
      next.state,
      next.message,
      next.sessions,
      next.pending,
      next.appVersion,
    ]);
    if (!force && key === lastKey) return;
    lastKey = key;
    next.seq = ++seq;
    current = next;
    broadcast(current);
  }

  // ------------------------------------------------------------ event pump ---

  function handleEvent(event) {
    const type = typeof event?.type === "string" ? event.type : "";
    if (!type) return;
    const data = event.data ?? event.properties ?? {};

    if (type === "permission.asked") {
      addPermission(data);
      return;
    }
    if (type === "permission.replied") {
      const sessionID = String(data.sessionID ?? "");
      const requestID = String(data.requestID ?? "");
      const key = `${sessionID}\u0000${requestID}`;
      permissions.delete(key);
      if (requestID) settledPermissions.add(key);
      markWorking(sessionID, "Continuing...", { touch: true });
      return;
    }
    if (type === "form.created") {
      addForm(data.form);
      return;
    }
    if (type === "form.replied" || type === "form.cancelled") {
      const id = String(data.id ?? "");
      const sessionID = String(data.sessionID ?? "");
      if (id) {
        forms.delete(id);
        settledForms.add(id);
      }
      markWorking(sessionID, "Continuing...", { touch: true });
      return;
    }

    if (type === "session.idle") {
      markReady(data.sessionID);
      publish();
      return;
    }
    if (type === "session.execution.succeeded") {
      markReady(data.sessionID, "Task completed. Ready for next prompt.");
      publish();
      return;
    }
    if (type === "session.execution.failed") {
      markReady(data.sessionID, "Task failed. Ready for next prompt.");
      publish();
      return;
    }
    if (type === "session.execution.interrupted") {
      const reason = typeof data.reason === "string" ? data.reason : "";
      markReady(data.sessionID, reason === "user" || reason === "shutdown" || reason === "superseded" || reason === "inactivity"
        ? "Stopped. Ready for next prompt."
        : "Stopped. Ready for next prompt.");
      publish();
      return;
    }
    if (type === "session.deleted" || type === "session.archived") {
      dropSession(String(data.sessionID ?? data.id ?? ""));
      publish();
      return;
    }

    const sessionID = typeof data.sessionID === "string" ? data.sessionID : "";

    if (type === "session.retry.scheduled") {
      const attempt = Number.isFinite(Number(data.attempt)) ? Number(data.attempt) : 1;
      const at = Number(data.at);
      let message = `Retrying (attempt ${attempt})...`;
      if (Number.isFinite(at) && at > 0) {
        const seconds = Math.max(1, Math.round((at - Date.now()) / 1000));
        message = `Retrying in ${seconds}s (attempt ${attempt})...`;
      }
      markWorking(sessionID, message, { touch: true });
      publish();
      return;
    }

    if (type === "session.tool.input.started") {
      if (sessionID) {
        const session = ensureSession(sessionID);
        const toolID = String(data.id ?? "");
        const toolName = clip(data.name, 32) || "tool";
        if (toolID) session.tools.set(toolID, toolName);
        markWorking(sessionID, `Running tool: ${toolName}`, { touch: true });
      }
      publish();
      return;
    }

    if (type === "session.tool.called") {
      if (sessionID) {
        const session = ensureSession(sessionID);
        const toolID = String(data.id ?? "");
        const toolName = session.tools.get(toolID) || "tool";
        markWorking(sessionID, `Running tool: ${toolName}`, { touch: true });
      }
      publish();
      return;
    }

    if (type === "session.tool.progress") {
      if (sessionID) {
        const session = sessions.get(sessionID);
        const toolID = String(data.id ?? "");
        const toolName = session?.tools.get(toolID);
        markWorking(sessionID, toolName ? `Running tool: ${toolName}` : "Running tool...");
      }
      publish();
      return;
    }

    if (type === "session.shell.started") {
      markWorking(sessionID, "Running command...", { touch: true });
      publish();
      return;
    }

    if (type === "session.reasoning.started" || type === "session.text.started") {
      const message = type === "session.reasoning.started" ? "Thinking..." : "Generating response...";
      markWorking(sessionID, message, { touch: true });
      publish();
      return;
    }

    if (DELTA_EVENTS.has(type)) {
      if (sessionID) {
        const message = DELTA_EVENTS.get(type);
        const session = sessions.get(sessionID);
        // During tool-input streaming keep the established tool message if one exists.
        if (type === "session.tool.input.delta" && session && session.message.startsWith("Running tool:")) {
          markWorking(sessionID, session.message);
        } else {
          markWorking(sessionID, message);
        }
      }
      publish();
      return;
    }

    if (WORKING_EVENTS.has(type)) {
      markWorking(sessionID, WORKING_EVENTS.get(type), { touch: true });
      publish();
      return;
    }

    // Defensive support for status events from older servers or adapters.
    if (type === "session.status") {
      const status = data.status;
      const kind = typeof status === "string" ? status : status?.type;
      if (typeof kind === "string") {
        const normalized = kind.toLowerCase();
        if (normalized === "idle") {
          markReady(sessionID);
        } else if (["busy", "retry", "running", "working", "active", "pending"].includes(normalized)) {
          markWorking(sessionID, normalized === "retry" ? "Retrying..." : (sessions.get(sessionID)?.message || "Working..."), { touch: true });
        }
      }
      publish();
      return;
    }

    if (type === "session.error") {
      markReady(sessionID, "Task failed. Ready for next prompt.");
      publish();
    }
  }

  async function runSubscription() {
    while (!closed && !controller.signal.aborted) {
      try {
        for await (const event of ctx.event.subscribe({ signal: controller.signal })) {
          if (closed) break;
          try {
            handleEvent(event);
          } catch {
            // A malformed or unfamiliar event must never break the status stream.
          }
        }
      } catch {
        // Stream ended or failed; retry below while the plugin is still active.
      }
      if (closed || controller.signal.aborted) break;
      await new Promise((resolve) => {
        const timer = setTimeout(resolve, 1000);
        timer.unref?.();
      });
    }
  }

  async function seedFromServer() {
    try {
      const listed = await ctx.session.list({ limit: 20 });
      const items = listFrom(listed)
        .filter((item) => item && typeof item.id === "string")
        .sort((a, b) => Number(b?.time?.updated ?? 0) - Number(a?.time?.updated ?? 0))
        .slice(0, 20);

      for (const item of items) {
        if (closed) return;
        const sessionID = item.id;
        const [formResult, permissionResult] = await Promise.allSettled([
          ctx.session.form.list({ sessionID }),
          ctx.permission.list({ sessionID }),
        ]);
        if (formResult.status === "fulfilled") {
          for (const form of listFrom(formResult.value)) {
            const state = form?.state?.status;
            if (state && state !== "pending") continue;
            addForm(form, true);
          }
        }
        if (permissionResult.status === "fulfilled") {
          for (const permission of listFrom(permissionResult.value)) {
            addPermission(permission, true);
          }
        }
      }
      publish();
    } catch {
      // Older servers or locations without these APIs still get live events.
    }
  }

  // ------------------------------------------------------ socket leadership ---

  function clearRetry() {
    if (retryTimer) {
      clearTimeout(retryTimer);
      retryTimer = null;
    }
  }

  function scheduleRetry(ms) {
    if (closed || leader) return;
    clearRetry();
    retryTimer = setTimeout(() => {
      retryTimer = null;
      tryLead();
    }, ms);
    retryTimer.unref?.();
  }

  function probeExisting(callback) {
    let settled = false;
    const finish = (alive) => {
      if (settled) return;
      settled = true;
      try {
        socket.destroy();
      } catch {
        // ignore
      }
      callback(alive);
    };
    const socket = net.createConnection(sockPath);
    socket.once("connect", () => finish(true));
    socket.once("error", () => finish(false));
    socket.setTimeout(600, () => finish(true)); // busy live socket: do not steal or unlink
  }

  function startListening() {
    if (closed || leader) return;
    try {
      fs.mkdirSync(path.dirname(sockPath), { recursive: true, mode: 0o700 });
      fs.chmodSync(path.dirname(sockPath), 0o700);
    } catch {
      // The listen attempt below reports a useful error state by retrying.
    }

    let candidate;
    candidate = net.createServer((socket) => {
      if (!leader || closed) {
        try {
          socket.destroy();
        } catch {
          // ignore
        }
        return;
      }
      socket.setEncoding("utf8");
      socket.unref?.();
      clients.add(socket);
      socket.on("close", () => clients.delete(socket));
      socket.on("error", () => {
        clients.delete(socket);
        try {
          socket.destroy();
        } catch {
          // ignore
        }
      });
      socket.on("data", (chunk) => {
        // Clients do not need to send anything; answer a ping with the latest
        // snapshot for diagnostics and keep the wire protocol one-way.
        if (String(chunk).includes("ping") && current) {
          try {
            socket.write(line(current));
          } catch {
            // ignore
          }
        }
      });
      if (current) {
        try {
          socket.write(line(current));
        } catch {
          // ignore
        }
      }
    });

    candidate.once("listening", () => {
      if (closed) {
        try {
          candidate.close();
        } catch {
          // ignore
        }
        try {
          fs.unlinkSync(sockPath);
        } catch {
          // ignore
        }
        return;
      }
      server = candidate;
      leader = true;
      probing = false;
      try {
        fs.chmodSync(sockPath, 0o600);
      } catch {
        // Best-effort; the runtime directory is already user-only.
      }
      candidate.on("error", () => {
        // Never crash the OpenCode server because a status socket failed.
      });
      candidate.unref?.();
      publish(true);
    });

    candidate.once("error", () => {
      probing = false;
      try {
        candidate.close();
      } catch {
        // ignore
      }
      scheduleRetry(900);
    });

    try {
      candidate.listen(sockPath);
    } catch {
      probing = false;
      scheduleRetry(1200);
    }
  }

  function tryLead() {
    if (closed || leader || probing) return;
    probing = true;
    fs.stat(sockPath, (statError) => {
      if (closed || leader) {
        probing = false;
        return;
      }
      if (statError) {
        probing = false;
        startListening();
        return;
      }
      probeExisting((alive) => {
        if (closed || leader) {
          probing = false;
          return;
        }
        if (alive) {
          probing = false;
          scheduleRetry(1800);
          return;
        }
        fs.stat(sockPath, (secondError, secondStat) => {
          if (closed || leader) {
            probing = false;
            return;
          }
          const age = secondError ? Infinity : Date.now() - secondStat.mtimeMs;
          if (age > 900) {
            try {
              fs.unlinkSync(sockPath);
            } catch {
              // Someone else may have cleaned it up first; listening decides the leader.
            }
            probing = false;
            startListening();
          } else {
            probing = false;
            scheduleRetry(700);
          }
        });
      });
    });
  }

  function cleanup() {
    if (closed) return;
    closed = true;
    clearRetry();
    try {
      controller.abort();
    } catch {
      // ignore
    }
    if (exitHook) {
      try {
        process.removeListener("exit", exitHook);
      } catch {
        // ignore
      }
      exitHook = null;
    }
    for (const socket of clients) {
      try {
        socket.destroy();
      } catch {
        // ignore
      }
    }
    clients.clear();
    const owned = leader;
    const active = server;
    leader = false;
    server = null;
    if (active) {
      try {
        active.close();
      } catch {
        // ignore
      }
    }
    if (owned) {
      try {
        fs.unlinkSync(sockPath);
      } catch {
        // already removed or replaced
      }
    }
  }

  // --------------------------------------------------------------- startup ---

  publish(true);
  exitHook = () => {
    // Synchronous best-effort cleanup on abrupt process exit.
    if (!closed) {
      const owned = leader;
      closed = true;
      leader = false;
      if (owned) {
        try {
          fs.unlinkSync(sockPath);
        } catch {
          // ignore
        }
      }
    }
  };
  process.once("exit", exitHook);

  void runSubscription();
  void seedFromServer();
  // Give an existing leader a chance to answer before the first probe; this
  // also avoids touching a just-created socket during a multi-location load.
  retryTimer = setTimeout(() => {
    retryTimer = null;
    tryLead();
  }, 250);
  retryTimer.unref?.();

  return cleanup;
}

export default Plugin.define({
  id: "ai-traffic-light",
  setup(ctx) {
    return createBridge(ctx);
  },
});
