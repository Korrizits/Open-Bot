"use strict";

const assert = require("node:assert/strict");
const path = require("node:path");
const test = require("node:test");

const root = path.resolve(__dirname, "..");
const {
  patchHostAgentIdentitySource,
  patchWindowsAppUserModelIdSource,
  patchRendererComposerIdentitySource,
  patchSettingsViewSource,
  replaceFunction,
  verifyBrowserSeatLifecycleSource,
  verifyClosedSessionDeletionSource,
  verifyHostComputerSeatRoutingSource,
  verifyComputerResultEvidenceSource,
  verifyParallelGroupDispatchSource,
  verifyHostAgentIdentitySource,
  verifyLocalExecComputerIsolationSource,
  verifyRendererComposerIdentitySource,
  verifyRendererRuntimeBindingsSource,
  verifySettingsViewSource,
} = require(path.join(root, "scripts", "patch-app.cjs"));

test("Windows application id is inserted before the 0.24 Electron app chain", () => {
  const source = `const ready = true;
Ot.app
  .whenReady()
  .then(async () => {
    return ready;
  });
`;
  const patched = patchWindowsAppUserModelIdSource(source);
  assert.match(
    patched,
    /Ot\.app\.setAppUserModelId\("io\.github\.limonlimez\.openbot"\);/,
  );
  assert.match(patched, /\nOt\.app\n  \.whenReady\(\)/);
  assert.doesNotMatch(patched, /\n\s*\.setAppUserModelId/);
});

function parallelGroupDispatchFixture(parallel = true) {
  return `function groupOrchestratorDeps(session) {
  return {
    groupId: session.id,
    taskTracker: process.env.GROK_BOT_WINDOWS_COMPUTER_BRIDGE
      ? require(process.env.GROK_BOT_WINDOWS_COMPUTER_BRIDGE).groupTaskTracker
      : null,
  };
}
function runGroupTurn() {
  const groupTaskTracker = this.deps.taskTracker?.groupTaskTracker;
  this.deps.taskTracker?.begin({ groupId: this.deps.groupId });
  this.deps.taskTracker?.complete(this.deps.groupId, task?.id);
  this.deps.taskTracker?.updateMember(this.deps.groupId, task?.id, member.id, "working");
  this.deps.taskTracker?.updateMember(this.deps.groupId, task?.id, member.id, sent.length > 0 ? "complete" : "passed");
  this.deps.taskTracker?.updateMember(this.deps.groupId, task?.id, member.id, "blocked");
  const isWindingDown = round > 1;
  const turns = round === 0
    ? ${parallel ? "await Promise.all(speakerIds.map(runMember))" : "await speakerIds.map(runMember)"}
    : await (async () => {
        const ordered = [];
        for (const memberId of speakerIds) ordered.push(await runMember(memberId));
        return ordered;
      })();
}`;
}

test("group opening dispatch is parallel, tracked, and keeps later rounds ordered", () => {
  assert.doesNotThrow(() =>
    verifyParallelGroupDispatchSource(parallelGroupDispatchFixture(true)),
  );
  assert.throws(
    () =>
      verifyParallelGroupDispatchSource(parallelGroupDispatchFixture(false)),
    /Promise\.all/i,
  );
});

function closedSessionDeletionFixture(withDatabaseClose = true, withWorkerClose = true) {
  return `const __openBotSandDbHandles = new Map();
function agentExists(e) { return !e.includes(".open-bot-deleted"); }
class Manager {
  async deleteAgents(agentIds) {
    const ids = new Set(agentIds);
    try {
      return await this.runDeleteAgents(ids);
    } catch (error4) {
      console.error("[sand] deleteAgents failed for " + [...ids].join(",") + ": " + errorLogTag(error4));
      throw error4;
    }
  }
  async runDeleteAgents(ids) {
    const closeAgentBlobWorker = async () => {};
    const closeAllAgentBlobWorkers = async () => {};
    const closeTrackedAgentDbs = () => {};
    const quarantineLockedSession = async (agentId) => {
      const sourceDir = this.tm.sessionStore.getAgentDir(agentId);
      await fs.writeFile(path.join(sourceDir, ".open-bot-deleted"), "{}");
      publishTranscriptMutation({ kind: "agent-removed", agentId });
    };
    const deleteSessionAfterWorkersStop = async (agentId) => {
      const attempts = process.platform === "win32" ? 2 : 1;
      let lastError;
      for (let attempt = 0; attempt < attempts; attempt += 1) {
        try {
          await closeAgentBlobWorker(agentId);
          closeTrackedAgentDbs(agentId);
          await this.tm.sessionStore.deleteSession(agentId);
          return;
        } catch (error) {
          lastError = error;
          const transientLock = ["EBUSY", "EPERM", "ENOTEMPTY"].includes(error?.code) ||
            /\\b(?:EBUSY|EPERM|ENOTEMPTY)\\b/.test(String(error?.message || ""));
          if (!transientLock) throw error;
          if (attempt === attempts - 1) {
            await quarantineLockedSession(agentId);
            return;
          }
          await new Promise((resolve) => setTimeout(resolve, Math.min(75 * (attempt + 1), 1000)));
        }
      }
      throw lastError;
    };
    this.tm.sessions.activeSession = { id: "active", agentStore: { dispose: async () => {} }, db: { close: () => {} } };
    const active = this.tm.sessions.activeSession;
    for (const p of ids) {
      const openSession = this.tm.sessions.liveSessions.get(p);
      if (openSession != null) {
        await openSession.agentStore.dispose();
        ${withDatabaseClose ? "openSession.db.close({ checkpoint: true });" : ""}
        ${withWorkerClose ? "await closeAgentBlobWorker(p);" : ""}
      }
      closeTrackedAgentDbs(p);
      this.tm.runnerRegistry.runners.delete(p);
      this.tm.sessions.liveSessions.delete(p);
      await deleteSessionAfterWorkersStop(p);
    }
    this.tm.unwatchActiveSession();
    await active.agentStore.dispose();
    ${withDatabaseClose ? "active.db.close({ checkpoint: true });" : ""}
    this.tm.sessions.activeSession = null;
    await this.tm.runLifecycle.retireSession(active);
    this.tm.runLifecycle.closeSessionWhenIdle(active);
    ${withWorkerClose ? "await closeAllAgentBlobWorkers();" : ""}
    await deleteSessionAfterWorkersStop(active.id);
  }
  async interruptAgentForDeletion() {}
}`;
}

test("bot deletion closes databases and blob workers before removing data", () => {
  assert.doesNotThrow(() =>
    verifyClosedSessionDeletionSource(closedSessionDeletionFixture(true)),
  );
  assert.throws(
    () =>
      verifyClosedSessionDeletionSource(closedSessionDeletionFixture(false)),
    /db\.close/i,
  );
  assert.throws(
    () => verifyClosedSessionDeletionSource(closedSessionDeletionFixture(true, false)),
    /closeAgentBlobWorker/i,
  );
  assert.throws(
    () =>
      verifyClosedSessionDeletionSource(
        closedSessionDeletionFixture(true).replaceAll("\\b", "\b"),
      ),
    /EBUSY\|EPERM\|ENOTEMPTY/i,
  );
  assert.throws(
    () =>
      verifyClosedSessionDeletionSource(
        closedSessionDeletionFixture(true).replace(
          "const active = this.tm.sessions.activeSession;",
          "const active = await this.tm.sessions.tryEnsureSession();",
        ),
      ),
    /does not open a worker/i,
  );
});

function computerResultEvidenceFixture(includeEvidence = true) {
  return `function fYa(t, e) {
  const n = t.result.value;
  const r = ["Computer action ran on the box desktop."];
  ${
    includeEvidence
      ? `n.log != null && n.log.length > 0 && r.push(n.log);`
      : ""
  }
  return r.join("\\n");
}
function cio(output, operation) { return output; }
const mime = process.env.GROK_BOT_WINDOWS_COMPUTER_BRIDGE ? "image/png" : "image/webp";
`;
}

test("Computer result summaries preserve readable page evidence beside screenshots", () => {
  assert.doesNotThrow(() =>
    verifyComputerResultEvidenceSource(computerResultEvidenceFixture(true)),
  );
  assert.throws(
    () =>
      verifyComputerResultEvidenceSource(computerResultEvidenceFixture(false)),
    /result text and correct screenshot MIME/i,
  );
});

function browserSeatLifecycleFixture() {
  return `function xto(t) {
  const mintAgent = async (args) => {
    const f = await t.createAgent(args);
    try {
      const seatBridgePath = process.env.GROK_BOT_WINDOWS_COMPUTER_BRIDGE;
      if (process.env.GROK_BOT_USE_LOCAL_COMPUTER === "1" && seatBridgePath) {
        await require(seatBridgePath).manager.ensureSeat(f.agent.id);
      }
    } catch (error) {
      console.error("seat provision failed", error);
    }
    analytics.markActive("user_action");
    return f;
  };
  return {
    deleteAgent: async (args) => {
      const w = args.id;
      const result = await t.deleteAgent(w);
      try {
        const seatBridgePath = process.env.GROK_BOT_WINDOWS_COMPUTER_BRIDGE;
        if (seatBridgePath) await require(seatBridgePath).manager.closeSeatForKey(w);
      } catch (error) {
        console.error("seat close failed", error);
      }
      await t.releaseAgentBox(w);
      return result;
    },
    mintAgent,
  };
}
var Ato = true;
`;
}

function computerSeatRoutingFixture() {
  return `async function dio(t, e, n, r) {
  const bridgePath = process.env.GROK_BOT_WINDOWS_COMPUTER_BRIDGE?.trim();
  const useLocalComputer = process.env.GROK_BOT_USE_LOCAL_COMPUTER === "1";
  const seatKey = typeof n.seatKey === "string" ? n.seatKey.trim() : "";
  if (useLocalComputer && (!bridgePath || !seatKey)) {
    throw new Error("A stable employee browser-seat key is required in local computer mode.");
  }
  const computerUse = useLocalComputer
    ? require(bridgePath).createExecutor({ ComputerUseResult: Xd, ComputerUseSuccess: GI, ComputerUseError: Zd, Coordinate: ns, seatKey })
    : e.get(ac);
  return await computerUse.execute(t, r);
}
function Zro(toolCallId) { return toolCallId; }
function createOpenBotConnectedAppsSearchTool() { return { name: "SearchConnectedApps" }; }
function createOpenBotConnectedAppsExecuteTool() {
  const args = { direct_user_request: false };
  return { name: "RunConnectedAppAction", userAuthorizedWrite: args.direct_user_request === true };
}
function buildTurnTools(t, turn, props) {
  const tools = [];
  const openBotComposio = { status: () => ({ configured: true }) };
  if (!t.isSubagentRunner && openBotComposio?.status().configured === true) {
    tools.push(createOpenBotConnectedAppsSearchTool(openBotComposio), createOpenBotConnectedAppsExecuteTool(openBotComposio));
  }
  if (!t.isSubagentRunner && process.env.GROK_BOT_USE_LOCAL_COMPUTER === "1") {
    tools.push(
      createComputerTool(remoteBoxResourceAccessor, {
        getPersistImage: () => t.persistImage,
        seatKey: t.resolveBoxId(),
      }),
    );
  }
  tools.push(
    createScreenshotTool(remoteBoxResourceAccessor, {
      getPersistImage: () => t.persistImage,
      seatKey: t.resolveBoxId(),
    }),
  );
  return tools;
}
const remoteBox = process.env.GROK_BOT_USE_LOCAL_COMPUTER === "1" ? w.box : vendorBox;
const browserSubagent = process.env.GROK_BOT_USE_LOCAL_COMPUTER === "1" ? false : b.isBrowserUseSubagentEnabled();
const directGuidance = ["Use Computer directly for browser and desktop work", "A denied Shell call does not mean browser access is blocked", "real per-action computer policy"];
`;
}

function localExecFixture() {
  return `function buildLocalExecManager(root, maxFileBytes) {
  const registry3 = new RegistryResourceAccessor();
  registry3.register(shellStreamExecutorResource, shellStreamExecutor);
  return SimpleControlledExecManager.fromResources(registry3);
}
function afterBuildLocalExecManager() {}
`;
}

function hostFixture() {
  return `function createCursorSandInference(options2) {
  return {
    createSession(onRequestId, sessionOptions) {
      const storedBrowserUseModel = sessionOptions?.storedBrowserUseModel;
      const requestedModel = resolveSandRequestedModel({ sessionOptions });
      const session = createCursorInferencePromptSession({
        getAccessToken: options2.getAccessToken,
        getMachineId: options2.getMachineId,
        requestedModel: requestedModel,
        onRequestId,
      });
      return session;
    },
  };
}
const main = true;
        const mainSessionOptions = {
          modelId: host.subagentModelId,
          inferenceReason: host.inferenceReason,
        };
const session = mainSessionOptions;
`;
}

function composerFixture() {
  const composerProps = `m.jsx(
      vYe,
      {
        attachmentNotice: s.attachmentNoticeMessage,
      },
    )`;
  return `function renamedComposerOwner(n) {
  return {
    newChatComposer: ${composerProps},
    currentTypingRoomId: n.currentTypingRoomId,
    secondaryComposer: ${composerProps},
  };
}
function gMn(n) {
  const e = be.c(262),
    {
      isSendingPaused: t,
      registerControls: s,
    } = n;
  let nt;
  return (
    e[258] !== ba || e[259] !== Do || e[260] !== Ot
      ? ((nt = m.jsx("form", { className: ba, onSubmit: Do, children: Ot })),
        (e[258] = ba),
        (e[259] = Do),
        (e[260] = Ot),
        (e[261] = nt))
      : (nt = e[261]),
    nt
  );
}
function afterComposer(n) {}
`;
}

function settingsFixture() {
  return `function Us(){
  const cursorAuth = true;
  const cls = D("sand-settings-general", "stock");
  const h = cursorAuth, n = 1, c = 2, m = 3, o = 4, p = 5, y = 6, d = 7;
  return l.jsx(os,{children:l.jsx("div",{className:cls,children: [h, n, c, m, o, p, y, d]})});
}
function Ta(s) { return s; }
`;
}

test("host patch carries the stable current bot id into the main inference session", () => {
  const patched = patchHostAgentIdentitySource(hostFixture());
  assert.doesNotThrow(() => verifyHostAgentIdentitySource(patched));
  const agentId = patched.indexOf("agentId: host.resolveBoxId(),");
  const modelId = patched.indexOf("modelId: host.subagentModelId,");
  assert.ok(agentId >= 0 && agentId < modelId);
  assert.match(
    patched,
    /getMachineId: options2\.getMachineId,\n        agentId: sessionOptions\?\.agentId,\n        requestedModel:/,
  );
  assert.throws(
    () => patchHostAgentIdentitySource(patched),
    /ambiguous|not found/,
  );
  assert.throws(
    () =>
      verifyHostAgentIdentitySource(
        patched.replace("host.resolveBoxId()", "host.getConversationId()"),
      ),
    /current bot id/,
  );
});

test("host verifier rejects dropping the bot id at the inference bridge boundary", () => {
  const patched = patchHostAgentIdentitySource(hostFixture());
  const mutated = patched.replace(
    "        agentId: sessionOptions?.agentId,\n",
    "",
  );
  assert.throws(
    () => verifyHostAgentIdentitySource(mutated),
    /local inference bridge receives the bot id/,
  );
});

test("browser-seat verifier binds provisioning to mint and cleanup to delete", () => {
  const source = browserSeatLifecycleFixture();
  assert.doesNotThrow(() => verifyBrowserSeatLifecycleSource(source));

  const oldFalsePass = source.replace(
    "await require(seatBridgePath).manager.ensureSeat(f.agent.id)",
    "await require(seatBridgePath).manager.ensureSeat(w)",
  );
  assert.match(oldFalsePass, /manager\.ensureSeat\(w\)/);
  assert.match(oldFalsePass, /manager\.closeSeatForKey\(w\)/);
  assert.throws(
    () => verifyBrowserSeatLifecycleSource(oldFalsePass),
    /successfully created 0\.24 bot provisions its browser seat before returning/,
  );

  const missingBatchCleanup = source.replace(
    "await require(seatBridgePath).manager.closeSeatForKey(w)",
    "await Promise.resolve(w)",
  );
  assert.throws(
    () => verifyBrowserSeatLifecycleSource(missingBatchCleanup),
    /each deleted 0\.24 bot closes its local browser seat before box release/,
  );
});

test("computer-seat verifier scopes Computer and Screenshot and fails closed", () => {
  const source = computerSeatRoutingFixture();
  assert.doesNotThrow(() => verifyHostComputerSeatRoutingSource(source));

  const screenshotWithoutSeat = source
    .replace("seatKey: t.resolveBoxId()", "seatKey: missingIdentity()");
  assert.throws(
    () => verifyHostComputerSeatRoutingSource(screenshotWithoutSeat),
    /each receive exactly one stable bot id/,
  );

  const sharedFallback = source.replace(
    `  if (useLocalComputer && (!bridgePath || !seatKey)) {
    throw new Error("A stable employee browser-seat key is required in local computer mode.");
  }
`,
    "",
  );
  assert.throws(
    () => verifyHostComputerSeatRoutingSource(sharedFallback),
    /Computer routing retains if \(useLocalComputer/,
  );

  const subagentOnly = source.replace(
    "Use Computer directly for browser and desktop work",
    "Use a browser subagent for browser and desktop work",
  );
  assert.throws(
    () => verifyHostComputerSeatRoutingSource(subagentOnly),
    /direct Computer retains Use Computer directly/,
  );
});

test("local-exec verifier rejects a shared computer executor without bot context", () => {
  const source = localExecFixture();
  assert.doesNotThrow(() => verifyLocalExecComputerIsolationSource(source));

  const unscoped = source.replace(
    "  return SimpleControlledExecManager.fromResources(registry3);",
    `  const bridgePath = process.env.GROK_BOT_WINDOWS_COMPUTER_BRIDGE;
  registry3.register(
    computerUseExecutorResource,
    require(bridgePath).createExecutor({ ComputerUseResult, ComputerUseSuccess, ComputerUseError, Coordinate }),
  );
  return SimpleControlledExecManager.fromResources(registry3);`,
  );
  assert.throws(
    () => verifyLocalExecComputerIsolationSource(unscoped),
    /shared local-exec daemon cannot expose an unscoped computer executor/,
  );
});

test("renderer patch tags every composer form with its owning bot id", () => {
  const patched = patchRendererComposerIdentitySource(composerFixture());
  assert.doesNotThrow(() => verifyRendererComposerIdentitySource(patched));
  assert.equal(patched.split("codexAgentId: n.currentAgentId,").length - 1, 2);
  assert.match(patched, /const e = be\.c\(263\),/);
  assert.match(patched, /"data-codex-agent-id": OpenBotCodexAgentId/);
  assert.match(patched, /e\[261\] !== OpenBotCodexAgentId/);
  assert.match(patched, /\(e\[262\] = nt\)/);
  assert.doesNotMatch(patched, /\be\[263\]/);
});

test("composer verifier rejects a stale React compiler cache mutation", () => {
  const patched = patchRendererComposerIdentitySource(composerFixture());
  const mutated = patched.replace("e[261] !== OpenBotCodexAgentId", "false");
  assert.throws(
    () => verifyRendererComposerIdentitySource(mutated),
    /DOM identity and memo cache/,
  );
});

test("settings patch replaces vendor cards with the local settings mount", () => {
  const patched = patchSettingsViewSource(settingsFixture());
  assert.doesNotThrow(() => verifySettingsViewSource(patched));
  const general = patched.slice(
    patched.indexOf("function Us()"),
    patched.indexOf("function Ta(s)"),
  );
  assert.match(general, /l\.jsx\(os,/);
  assert.match(general, /children:null/);
  assert.doesNotMatch(general, /cursorAuth|sand-account-card/);
});

test("settings verifier rejects a reintroduced vendor settings card", () => {
  const patched = patchSettingsViewSource(settingsFixture());
  assert.throws(
    () =>
      verifySettingsViewSource(
        patched.replace("children:null", "children:cursorAuth"),
      ),
    /general settings shell|local Open Bot settings mount/,
  );
});

test("function replacement recognizes async declarations without swallowing its neighbor", () => {
  const source = `function fUn(n) {
  return n;
}
async function hUn(n) {
  const [e, t, s] = await Promise.all([
    n.isOnboardingSeen(),
    n.isSignedIn(),
    n.countAgents(),
  ]);
  return { kind: "landed", gate: "onboarding", e, t, s };
}
function onboardingOwner() {
  return hUn({});
}
`;
  const patched = replaceFunction(
    source,
    ["isOnboardingSeen()", "isSignedIn()", "countAgents()"],
    `async function hUn(n) {
  if (await n.countAgents() > 0) n.markOnboardingSeen();
  return { kind: "landed", gate: "shell" };
}`,
    "local onboarding gate fixture",
  );

  assert.match(patched, /^function fUn\(n\)/m);
  assert.match(patched, /^async function hUn\(n\)/m);
  assert.match(patched, /return hUn\(\{\}\);/);
  assert.doesNotMatch(patched, /n\.isSignedIn\(\)/);
});

test("function replacement preserves trailing renderer aliases and verifies their uses", () => {
  const source = `function RRn(n, e) {
  n.startsWith("mcp-install:")
    ? DRn(e ?? n.slice(12))
    : n.startsWith("mcp:")
      ? jRn(n.slice(4))
      : A0t(n);
}
const FRn = Dme().actions,
  RWe = na.orgChart;
function zRn(n) {
  return [
    ((oe) => yPe(oe, n).kind === "available")(RWe),
    { id: RWe },
    { palette: FRn },
  ];
}
function commandPalette() {
  return [{
    id: "overlay:plugins",
    label: "Connected apps",
    onSelect: () => OpenBotConnectedApps?.open?.(),
  }];
}
async function hUn(n) {
  const count = await n.countAgents();
  if (count > 0) n.markOnboardingSeen();
  const warning = "The vendor sign-in gates xAI services";
  return { kind: "landed", gate: "shell", warning };
}
function onboardingOwner() {
  return hUn({});
}
`;
  const patched = replaceFunction(
    source,
    ['n.startsWith("mcp-install:")', 'n.startsWith("mcp:")'],
    `function RRn(n, e) {
  void n;
  void e;
}`,
    "plugin reference router fixture",
  );

  assert.match(
    patched,
    /^const FRn = Dme\(\)\.actions,\n  RWe = na\.orgChart;$/m,
  );
  assert.doesNotThrow(() => verifyRendererRuntimeBindingsSource(patched));
  assert.throws(
    () =>
      verifyRendererRuntimeBindingsSource(
        patched.replace("OpenBotConnectedApps?.open?.()", "openVendorPlugins()"),
      ),
    /command palette/,
  );
  assert.throws(
    () =>
      verifyRendererRuntimeBindingsSource(
        patched.replace("n.markOnboardingSeen()", "n.isSignedIn()"),
      ),
    /onboarding gate binding/,
  );
  assert.throws(
    () =>
      verifyRendererRuntimeBindingsSource(
        patched.replace('gate: "shell"', 'gate: "vendor"'),
      ),
    /onboarding gate binding/,
  );
});
