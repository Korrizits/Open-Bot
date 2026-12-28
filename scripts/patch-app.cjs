"use strict";

// Electron patches Node's fs APIs to mount .asar paths. The installer needs
// to read and write the archive itself, so disable that virtual-filesystem
// interception when the script is hosted by the user's Electron executable.
if (process.versions?.electron) process.noAsar = true;

const childProcess = require("node:child_process");
const crypto = require("node:crypto");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const asar = require("@electron/asar");
const babelParser = require("prettier/plugins/babel").parsers.babel;

const PROJECT_ROOT = path.resolve(__dirname, "..");
const SUPPORTED = Object.freeze({
  version: "0.24.0",
  appAsarSha256:
    "a4069303cddd59174b3c1b5491f5715f0423dc7b94832d75e71a4f9c4c3f9a1a",
});

function parseArgs(argv) {
  const args = {};
  for (let index = 0; index < argv.length; index += 1) {
    const value = argv[index];
    if (!value.startsWith("--")) continue;
    args[value.slice(2)] = argv[index + 1];
    index += 1;
  }
  return args;
}

function sha256(file) {
  return crypto
    .createHash("sha256")
    .update(fs.readFileSync(file))
    .digest("hex");
}

function pngDataUri(file) {
  const bytes = fs.readFileSync(file);
  if (
    bytes.length < 8 ||
    !bytes.subarray(0, 8).equals(Buffer.from("89504e470d0a1a0a", "hex"))
  )
    throw new Error(`Provider icon is not a PNG: ${file}`);
  return `data:image/png;base64,${bytes.toString("base64")}`;
}

function readJson(file) {
  return JSON.parse(fs.readFileSync(file, "utf8").replace(/^\uFEFF/, ""));
}

function writeText(file, value) {
  fs.mkdirSync(path.dirname(file), { recursive: true });
  fs.writeFileSync(file, value, "utf8");
}

function replaceOnce(text, before, after, label) {
  const first = text.indexOf(before);
  if (first < 0) throw new Error(`Patch anchor not found: ${label}`);
  if (text.indexOf(before, first + before.length) >= 0)
    throw new Error(`Patch anchor is ambiguous: ${label}`);
  return text.slice(0, first) + after + text.slice(first + before.length);
}

function replaceInRegion(text, regionStart, before, after, label) {
  const region = text.indexOf(regionStart);
  if (region < 0) throw new Error(`Patch region not found: ${label}`);
  const first = text.indexOf(before, region);
  if (first < 0) throw new Error(`Patch anchor not found: ${label}`);
  return text.slice(0, first) + after + text.slice(first + before.length);
}

function replaceAllExact(text, before, after, expected, label) {
  const count = text.split(before).length - 1;
  if (count !== expected)
    throw new Error(`Expected ${expected} ${label} anchor(s), found ${count}`);
  return text.split(before).join(after);
}

function replaceAllExactInRegion(
  text,
  regionStart,
  regionEnd,
  before,
  after,
  expected,
  label,
) {
  const startIndex = text.indexOf(regionStart);
  const endIndex = text.indexOf(regionEnd, startIndex + regionStart.length);
  if (startIndex < 0 || endIndex < 0)
    throw new Error(`Patch region not found: ${label}`);
  const region = text.slice(startIndex, endIndex);
  const count = region.split(before).length - 1;
  if (count !== expected)
    throw new Error(`Expected ${expected} ${label} anchor(s), found ${count}`);
  return (
    text.slice(0, startIndex) +
    region.split(before).join(after) +
    text.slice(endIndex)
  );
}

function sourceRegion(text, start, end, label) {
  const startIndex = text.indexOf(start);
  const endIndex = text.indexOf(end, startIndex + start.length);
  if (startIndex < 0 || endIndex < 0)
    throw new Error(`Local auth verifier could not find ${label}`);
  return text.slice(startIndex, endIndex);
}

function assertPatchInvariant(condition, label) {
  if (!condition)
    throw new Error(`Local auth isolation verification failed: ${label}`);
}

function topLevelFunctionRegions(text) {
  const starts = [
    ...text.matchAll(/^(?:async\s+)?function\s+[$A-Za-z_][$\w]*\s*\(/gm),
  ].map((match) => match.index);
  return starts.map((start, index) => ({
    start,
    source: text.slice(start, starts[index + 1] ?? text.length),
  }));
}

function exactFunctionRegion(text, candidate, label) {
  let parsed;
  try {
    parsed = babelParser.parse(candidate.source);
  } catch (error) {
    throw new Error(
      `Could not parse ${label} function boundary: ${error.message || error}`,
    );
  }
  const declaration = parsed?.program?.body?.[0];
  if (
    declaration?.type !== "FunctionDeclaration" ||
    declaration.start !== 0 ||
    !Number.isSafeInteger(declaration.end) ||
    declaration.end <= 0
  ) {
    throw new Error(`Could not resolve exact ${label} function boundary`);
  }
  const end = candidate.start + declaration.end;
  return {
    start: candidate.start,
    end,
    source: text.slice(candidate.start, end),
  };
}

function uniqueFunctionRegion(text, needles, label) {
  const matches = topLevelFunctionRegions(text)
    .filter(({ source }) => needles.every((needle) => source.includes(needle)))
    .map((candidate) => exactFunctionRegion(text, candidate, label))
    .filter(({ source }) => needles.every((needle) => source.includes(needle)));
  if (matches.length !== 1)
    throw new Error(`Expected one ${label} function, found ${matches.length}`);
  return matches[0];
}

function replaceOnceInFunction(text, needles, before, after, label) {
  const region = uniqueFunctionRegion(text, needles, label);
  const patched = replaceOnce(region.source, before, after, label);
  return text.slice(0, region.start) + patched + text.slice(region.end);
}

function replaceAllExactInFunction(
  text,
  needles,
  before,
  after,
  expected,
  label,
) {
  const region = uniqueFunctionRegion(text, needles, label);
  const patched = replaceAllExact(
    region.source,
    before,
    after,
    expected,
    label,
  );
  return text.slice(0, region.start) + patched + text.slice(region.end);
}

function replaceFunction(text, needles, replacement, label) {
  const region = uniqueFunctionRegion(text, needles, label);
  return (
    text.slice(0, region.start) + replacement + "\n" + text.slice(region.end)
  );
}

function functionName(region, label) {
  const match = /^(?:async\s+)?function\s+([$A-Za-z_][$\w]*)\s*\(/.exec(
    region.source,
  );
  if (match == null)
    throw new Error(`Could not resolve ${label} function name`);
  return match[1];
}

const STOCK_COWORKER_ACK_CHAIN =
  "        const executor = host.isSubagentRunner || isSilenceAllowed ? diskPressureExecutor : applyStartOfTurnAckReminder(applySendMessageReminder(diskPressureExecutor));";

function verifyCoworkerHostBehaviorSource(hostSource) {
  if (SUPPORTED.version === "0.24.0") {
    assertPatchInvariant(
      hostSource.includes("[first run] This is your very first turn.") &&
        hostSource.includes("Run getting-started as a real conversation") &&
        hostSource.includes("Nothing reaches the user unless it's inside a SendMessage"),
      "host retains the 0.24 first-run coworker onboarding behavior",
    );
    assertPatchInvariant(
      hostSource.includes("Reply first. On any turn a person opened") &&
        hostSource.includes("ack \\u2260 delivery") &&
        /t\.isSubagentRunner \|\| [\w$]+ \|\| [\w$]+ \? [\w$]+ : [\w$]+\([\w$]+\([\w$]+\)\)/.test(hostSource),
      "host retains the 0.24 acknowledgement and delivery middleware",
    );
    return;
  }
  assertPatchInvariant(
    hostSource.includes("var SAND_ONBOARDING_KICKSTART_PROMPT = [") &&
      hostSource.includes("[first run] This is your very first turn."),
    "host retains the stock first-run coworker onboarding cue",
  );
  assertPatchInvariant(
    hostSource.includes(STOCK_COWORKER_ACK_CHAIN),
    "host retains the stock start-of-turn acknowledgement middleware chain",
  );
}

function patchHostAgentIdentitySource(hostSource) {
  const modelMatches = [...hostSource.matchAll(/^\s+modelId:\s*([A-Za-z_$][\w$]*)\.subagentModelId,\s*$/gm)];
  if (modelMatches.length !== 1)
    throw new Error("Patch anchor not found or not unique: agent-scoped inference preferences");
  const modelIndex = modelMatches[0].index;
  const modelLineStart = hostSource.lastIndexOf("\n", modelIndex) + 1;
  const modelLine = hostSource.slice(modelLineStart, hostSource.indexOf("\n", modelIndex));
  const hostVariable = modelMatches[0][1];
  if (!hostVariable)
    throw new Error("Patch anchor not found: agent-scoped inference host");
  const precedingModelOptions = hostSource.slice(
    Math.max(0, modelLineStart - 300),
    modelLineStart,
  );
  if (precedingModelOptions.includes(`agentId: ${hostVariable}.resolveBoxId(),`))
    throw new Error("Patch anchor is ambiguous: agent identity already applied");
  const indentation = modelLine.match(/^\s*/)?.[0] ?? "";
  let text =
    hostSource.slice(0, modelLineStart) +
    `${indentation}agentId: ${hostVariable}.resolveBoxId(),\n` +
    hostSource.slice(modelLineStart);

  const modelResolutionIndex = text.indexOf("storedBrowserUseModel:");
  const requestedIndex = text.indexOf("requestedModel:", modelResolutionIndex);
  const machineIndex = text.lastIndexOf("getMachineId:", requestedIndex);
  if (requestedIndex < 0 || machineIndex < 0 || requestedIndex - machineIndex > 1000)
    throw new Error("Patch anchor not found: agent identity inference handoff");
  const requestedLineStart = text.lastIndexOf("\n", requestedIndex) + 1;
  const requestedLine = text.slice(requestedLineStart, text.indexOf("\n", requestedIndex));
  const sessionOptions = text
    .slice(text.lastIndexOf("createSession(", requestedIndex), requestedIndex)
    .match(/createSession\([^,]+,\s*([A-Za-z_$][\w$]*)\)/)?.[1];
  if (!sessionOptions)
    throw new Error("Patch anchor not found: inference session options identity");
  const requestedIndentation = requestedLine.match(/^\s*/)?.[0] ?? "";
  text =
    text.slice(0, requestedLineStart) +
    `${requestedIndentation}agentId: ${sessionOptions}?.agentId,\n` +
    text.slice(requestedLineStart);
  return text;
}

function verifyHostAgentIdentitySource(hostSource) {
  if (SUPPORTED.version === "0.24.0") {
    const mainIdentity = hostSource.match(
      /agentId:\s*([A-Za-z_$][\w$]*)\.resolveBoxId\(\),\s*\n\s*modelId:\s*\1\.subagentModelId,/,
    );
    assertPatchInvariant(
      mainIdentity != null,
      "0.24 main inference session carries the current bot id before model selection",
    );
    const handoffIdentity = hostSource.match(
      /agentId:\s*([A-Za-z_$][\w$]*)\?\.agentId,\s*\n\s*requestedModel:/,
    );
    assertPatchInvariant(
      handoffIdentity != null,
      "0.24 local inference bridge receives the bot id before model resolution",
    );
    return;
  }
  const sessionOptions = sourceRegion(
    hostSource,
    "        const mainSessionOptions = {",
    "        };",
    "main inference session options",
  );
  const agentId = sessionOptions.indexOf("agentId: host.resolveBoxId(),");
  const modelId = sessionOptions.indexOf("modelId: host.subagentModelId,");
  assertPatchInvariant(
    agentId >= 0 && agentId < modelId,
    "main inference session carries the current bot id before model selection",
  );
  const inferenceHandoff = sourceRegion(
    hostSource,
    "      const session = createCursorInferencePromptSession({",
    "      });",
    "local inference bridge handoff",
  );
  const handoffAgentId = inferenceHandoff.indexOf(
    "agentId: sessionOptions?.agentId,",
  );
  const requestedModel = inferenceHandoff.indexOf("requestedModel,");
  assertPatchInvariant(
    handoffAgentId >= 0 && handoffAgentId < requestedModel,
    "local inference bridge receives the bot id before model resolution",
  );
}

function verifyBrowserSeatLifecycleSource(hostSource) {
  if (SUPPORTED.version === "0.24.0") {
    const gatewayStart = hostSource.indexOf("function xto(t)");
    const gatewayEnd = hostSource.indexOf("var Ato", gatewayStart);
    const gateway = hostSource.slice(gatewayStart, gatewayEnd > gatewayStart ? gatewayEnd : gatewayStart + 20000);
    const create = gateway.indexOf("await require(seatBridgePath).manager.ensureSeat(f.agent.id)");
    const createTelemetry = gateway.indexOf('analytics.markActive("user_action")', create);
    const close = gateway.indexOf("await require(seatBridgePath).manager.closeSeatForKey(w)");
    const vendorRelease = gateway.indexOf("await t.releaseAgentBox(w)", close);
    assertPatchInvariant(
      gatewayStart >= 0 && create >= 0 && createTelemetry > create,
      "a successfully created 0.24 bot provisions its browser seat before returning",
    );
    assertPatchInvariant(
      close >= 0 && vendorRelease > close,
      "each deleted 0.24 bot closes its local browser seat before box release",
    );
    assertPatchInvariant(
      hostSource.split("manager.ensureSeat(f.agent.id)").length - 1 === 1 &&
        hostSource.split("manager.closeSeatForKey(w)").length - 1 === 1,
      "0.24 browser-seat provisioning and cleanup each occur exactly once",
    );
    return;
  }
  const gateway = uniqueFunctionRegion(
    hostSource,
    [
      "function createHostGatewayApi",
      "const mintAgent = async (args) =>",
      "deleteAgent: async (args) =>",
      "deleteAgents: async (args) =>",
    ],
    "host gateway API",
  ).source;
  const mintAgent = sourceRegion(
    gateway,
    "  const mintAgent = async (args) => {",
    "\n  };\n  return {",
    "agent mint lifecycle",
  );
  const mintResult = mintAgent.indexOf(
    "const result = await manager.createAgent(",
  );
  const ensureSeat = mintAgent.indexOf("manager.ensureSeat(result.agent.id)");
  const mintReturn = mintAgent.lastIndexOf("return result;");
  assertPatchInvariant(
    mintResult >= 0 && ensureSeat > mintResult && mintReturn > ensureSeat,
    "a successfully minted bot provisions its browser seat before returning",
  );
  assertPatchInvariant(
    mintAgent.split("manager.ensureSeat(result.agent.id)").length - 1 === 1 &&
      hostSource.split("manager.ensureSeat(result.agent.id)").length - 1 === 1,
    "browser-seat provisioning occurs exactly once and only in mintAgent",
  );

  const deleteAgent = sourceRegion(
    gateway,
    "    deleteAgent: async (args) => {",
    "\n    deleteAgents: async (args) => {",
    "single-agent delete lifecycle",
  );
  const deleteResult = deleteAgent.indexOf(
    "const result = await manager.deleteAgent(args.id);",
  );
  const closeSeat = deleteAgent.indexOf("manager.closeSeatForKey(args.id)");
  const deleteReturn = deleteAgent.lastIndexOf("return result;");
  assertPatchInvariant(
    deleteResult >= 0 && closeSeat > deleteResult && deleteReturn > closeSeat,
    "a deleted bot closes its browser seat before returning",
  );
  assertPatchInvariant(
    deleteAgent.split("manager.closeSeatForKey(args.id)").length - 1 === 1 &&
      hostSource.split("manager.closeSeatForKey(args.id)").length - 1 === 1,
    "single-agent browser-seat cleanup occurs exactly once in deleteAgent",
  );
  assertPatchInvariant(
    !deleteAgent.includes("manager.ensureSeat("),
    "agent deletion cannot provision a browser seat",
  );

  const deleteAgents = sourceRegion(
    gateway,
    "    deleteAgents: async (args) => {",
    "\n    duplicateAgent: (args) =>",
    "batch agent delete lifecycle",
  );
  const batchDeleteResult = deleteAgents.indexOf(
    "const result = await manager.deleteAgents(args.ids);",
  );
  const batchRelease = deleteAgents.indexOf("await deps.releaseAgentBox(id);");
  const batchClose = deleteAgents.indexOf("manager.closeSeatForKey(id)");
  const batchReturn = deleteAgents.lastIndexOf("return result;");
  assertPatchInvariant(
    batchDeleteResult >= 0 &&
      batchRelease > batchDeleteResult &&
      batchClose > batchRelease &&
      batchReturn > batchClose,
    "each successfully batch-deleted bot closes its browser seat before returning",
  );
  assertPatchInvariant(
    deleteAgents.split("manager.closeSeatForKey(id)").length - 1 === 1 &&
      hostSource.split("manager.closeSeatForKey(id)").length - 1 === 1,
    "batch browser-seat cleanup occurs exactly once inside the per-id delete loop",
  );
  assertPatchInvariant(
    !deleteAgents.includes("manager.ensureSeat("),
    "batch agent deletion cannot provision a browser seat",
  );
}

function verifyClosedSessionDeletionSource(hostSource) {
  if (SUPPORTED.version === "0.24.0") {
    const runStart = hostSource.indexOf("  async runDeleteAgents(");
    const runEnd = hostSource.indexOf("  async interruptAgentForDeletion(", runStart);
    const run = hostSource.slice(runStart, runEnd);
    for (const marker of [
      "this.tm.sessions.activeSession",
      "await openSession.agentStore.dispose()",
      "openSession.db.close({ checkpoint: true })",
      "await closeAgentBlobWorker(p)",
      "closeTrackedAgentDbs(p)",
      "await deleteSessionAfterWorkersStop(p)",
      "this.tm.unwatchActiveSession()",
      "await closeAllAgentBlobWorkers()",
      'path.join(sourceDir, ".open-bot-deleted")',
      '/\\b(?:EBUSY|EPERM|ENOTEMPTY)\\b/.test',
    ])
      assertPatchInvariant(run.includes(marker), `0.24 deletion retains ${marker}`);
    assertPatchInvariant(
      !run.includes("tryEnsureSession()") &&
        hostSource.includes("__openBotSandDbHandles") &&
        hostSource.includes("agentExists(e)") &&
        hostSource.includes(".open-bot-deleted"),
      "0.24 deletion does not open a worker and hides quarantined tombstones",
    );
    return;
  }
  const deleteAgents = sourceRegion(
    hostSource,
    "  async deleteAgents(agentIds) {",
    "  async runDeleteAgents(ids) {",
    "agent deletion error reporting",
  );
  assertPatchInvariant(
    deleteAgents.includes('"[sand] deleteAgents failed for "') &&
      deleteAgents.includes("errorLogTag(error4)"),
    "the host logs the actual local deletion failure before returning it to the client",
  );
  const runDeleteAgents = sourceRegion(
    hostSource,
    "  async runDeleteAgents(ids) {",
    "  // Stops a to-be-deleted agent's in-flight work before its data is removed.",
    "agent session cleanup before deletion",
  );
  assertPatchInvariant(
    runDeleteAgents.includes("const active = this.tm.sessions.activeSession;") &&
      !runDeleteAgents.includes("await this.tm.sessions.tryEnsureSession()"),
    "bot deletion uses the already-open active session instead of opening a new worker while deleting it",
  );
  const openSession = runDeleteAgents.indexOf(
    "const openSession = this.tm.sessions.liveSessions.get(id);",
  );
  const dispose = runDeleteAgents.indexOf(
    "await openSession.agentStore.dispose();",
  );
  const closeDatabase = runDeleteAgents.indexOf(
    "openSession.db.close({ checkpoint: true });",
  );
  const closeInactiveBlobWorker = runDeleteAgents.indexOf(
    "await closeAgentBlobWorker(id);",
  );
  const removeLive = runDeleteAgents.indexOf(
    "this.tm.sessions.liveSessions.delete(id);",
  );
  const nonActiveDeleteWithRetry = runDeleteAgents.indexOf(
    "await deleteSessionAfterWorkersStop(id);",
  );
  assertPatchInvariant(
    openSession >= 0 &&
      dispose > openSession &&
      closeDatabase > dispose &&
      closeInactiveBlobWorker > closeDatabase &&
      removeLive > closeDatabase &&
      nonActiveDeleteWithRetry > removeLive,
    "a non-active bot closes its database and per-agent blob worker before its session directory is deleted",
  );

  const activeDispose = runDeleteAgents.indexOf("await active.agentStore.dispose();");
  const unwatchActiveSession = runDeleteAgents.indexOf(
    "this.tm.unwatchActiveSession();",
  );
  const activeCloseDatabase = runDeleteAgents.indexOf(
    "active.db.close({ checkpoint: true });",
  );
  const closeActiveBlobWorkers = runDeleteAgents.indexOf(
    "await closeAllAgentBlobWorkers();",
  );
  const clearActiveSession = runDeleteAgents.indexOf(
    "this.tm.sessions.activeSession = null;",
  );
  const retireActiveSession = runDeleteAgents.indexOf(
    "await this.tm.runLifecycle.retireSession(active);",
  );
  const activeDeleteOnDisk = runDeleteAgents.indexOf(
    "await deleteSessionAfterWorkersStop(active.id);",
  );
  const retryHelper = runDeleteAgents.indexOf(
    "const deleteSessionAfterWorkersStop = async (agentId) => {",
  );
  const transientLockCheck = runDeleteAgents.indexOf(
    '["EBUSY", "EPERM", "ENOTEMPTY"].includes(error?.code)',
  );
  const serializedTransientLockCheck = runDeleteAgents.indexOf(
    "/\\b(?:EBUSY|EPERM|ENOTEMPTY)\\b/.test",
  );
  const retryCloseWorker = runDeleteAgents.indexOf(
    "await closeAgentBlobWorker(agentId);",
    retryHelper,
  );
  const retryCloseDatabase = runDeleteAgents.indexOf(
    "closeTrackedAgentDbs(agentId);",
    retryHelper,
  );
  const quarantineHelper = runDeleteAgents.indexOf(
    "const quarantineLockedSession = async (agentId) => {",
  );
  const quarantineCall = runDeleteAgents.indexOf(
    "await quarantineLockedSession(agentId);",
    retryHelper,
  );
  const persistentTombstone = runDeleteAgents.indexOf(
    'path.join(sourceDir, ".open-bot-deleted")',
    quarantineHelper,
  );
  const publishTombstoneRemoval = runDeleteAgents.indexOf(
    'publishTranscriptMutation({ kind: "agent-removed", agentId });',
    quarantineHelper,
  );
  assertPatchInvariant(
    serializedTransientLockCheck > transientLockCheck &&
      !runDeleteAgents.includes("\b"),
    "serialized Windows file-lock errors use real regex word boundaries",
  );
  assertPatchInvariant(
    retryHelper >= 0 &&
      transientLockCheck > retryHelper &&
      nonActiveDeleteWithRetry > closeDatabase &&
      retryCloseWorker > retryHelper &&
      retryCloseDatabase > retryCloseWorker &&
      quarantineHelper >= 0 &&
      quarantineHelper < retryHelper &&
      persistentTombstone > quarantineHelper &&
      publishTombstoneRemoval > persistentTombstone &&
      quarantineCall > transientLockCheck &&
      activeDispose >= 0 &&
      unwatchActiveSession >= 0 &&
      activeDispose > unwatchActiveSession &&
      activeCloseDatabase > activeDispose &&
      clearActiveSession > activeCloseDatabase &&
      retireActiveSession > clearActiveSession &&
      closeActiveBlobWorkers > retireActiveSession &&
      activeDeleteOnDisk > closeActiveBlobWorkers,
    "bot deletion detaches active-session watchers and re-closes transient Windows file locks before each retry",
  );
}

function verifyHostComputerSeatRoutingSource(hostSource) {
  if (SUPPORTED.version === "0.24.0") {
    const execute = sourceRegion(
      hostSource,
      "async function dio(t, e, n, r)",
      "\nfunction Zro",
      "0.24 employee-scoped computer executor",
    );
    for (const marker of [
      'const useLocalComputer = process.env.GROK_BOT_USE_LOCAL_COMPUTER === "1";',
      'const seatKey = typeof n.seatKey === "string" ? n.seatKey.trim() : "";',
      "if (useLocalComputer && (!bridgePath || !seatKey))",
      "ComputerUseResult: Xd",
      "ComputerUseSuccess: GI",
      "ComputerUseError: Zd",
      "Coordinate: ns",
      ": e.get(ac)",
    ]) assertPatchInvariant(execute.includes(marker), `0.24 Computer routing retains ${marker}`);
    assertPatchInvariant(
      hostSource.includes('name: "SearchConnectedApps"') &&
        hostSource.includes('name: "RunConnectedAppAction"') &&
        hostSource.includes("openBotComposio?.status().configured === true") &&
        hostSource.includes("userAuthorizedWrite: args.direct_user_request === true"),
      "configured local Connected Apps expose bounded model tools",
    );
    for (const marker of [
      "seatKey: t.resolveBoxId()",
      "Use Computer directly for browser and desktop work",
      "A denied Shell call does not mean browser access is blocked",
      "real per-action computer policy",
      'process.env.GROK_BOT_USE_LOCAL_COMPUTER === "1" ? w.box',
      'process.env.GROK_BOT_USE_LOCAL_COMPUTER === "1" ? false : b.isBrowserUseSubagentEnabled()',
    ]) assertPatchInvariant(hostSource.includes(marker), `0.24 direct Computer retains ${marker}`);
    assertPatchInvariant(
      hostSource.split("seatKey: t.resolveBoxId()").length - 1 === 2,
      "0.24 Computer and Screenshot each receive exactly one stable bot id",
    );
    return;
  }
  const execute = sourceRegion(
    hostSource,
    "async function executeAndPersistComputerUse",
    "\nfunction createScreenshotArgs",
    "employee-scoped computer executor",
  );
  const localMode = execute.indexOf(
    'const useLocalComputer = process.env.GROK_BOT_USE_LOCAL_COMPUTER === "1";',
  );
  const seatIdentity = execute.indexOf(
    'const seatKey = typeof deps.seatKey === "string" ? deps.seatKey.trim() : "";',
  );
  const failClosed = execute.indexOf(
    "if (useLocalComputer && (!bridgePath || !seatKey))",
  );
  const localExecutor = execute.indexOf(
    "require(bridgePath).createExecutor({ ComputerUseResult, ComputerUseSuccess, ComputerUseError, Coordinate, seatKey })",
  );
  const vendorExecutor = execute.indexOf(
    "resourceAccessor.get(computerUseExecutorResource)",
  );
  assertPatchInvariant(
    localMode >= 0 &&
      seatIdentity > localMode &&
      failClosed > seatIdentity &&
      localExecutor > failClosed &&
      vendorExecutor > localExecutor,
    "local Computer and Screenshot execution fails closed before creating an employee-scoped executor",
  );
  assertPatchInvariant(
    execute.includes(
      'throw new Error("A stable employee browser-seat key is required in local computer mode.")',
    ) && !execute.includes("default-seat"),
    "the host executor cannot fall back to a shared browser seat",
  );

  const tools = uniqueFunctionRegion(
    hostSource,
    [
      "function buildTurnTools",
      "createComputerTool(remoteBoxResourceAccessor",
      "createScreenshotTool(remoteBoxResourceAccessor",
    ],
    "turn tool assembly",
  ).source;
  assertPatchInvariant(
    hostSource.includes('name: "SearchConnectedApps"') &&
      hostSource.includes('name: "RunConnectedAppAction"') &&
      hostSource.includes("openBotComposio?.status().configured === true") &&
      hostSource.includes(
        "userAuthorizedWrite: args.direct_user_request === true",
      ),
    "configured Composio sessions expose bounded search and explicitly authorized action tools",
  );
  const localMainRegistration = tools.indexOf(
    'if ((host.isComputerUseSubagent || (!host.isSubagentRunner && !host.isSharedRoomRunner && process.env.GROK_BOT_USE_LOCAL_COMPUTER === "1")) && host.remoteBoxHasDesktop && host.getRemoteBoxAvailable()) {',
  );
  const computerRegistration = tools.indexOf(
    "createComputerTool(remoteBoxResourceAccessor, {",
  );
  assertPatchInvariant(
    localMainRegistration >= 0 && computerRegistration > localMainRegistration,
    "local private and same-user group turns receive the direct employee-scoped Computer tool",
  );
  const computer = sourceRegion(
    tools,
    "createComputerTool(remoteBoxResourceAccessor, {",
    "\n  if (host.isBrowserUseSubagent",
    "Computer tool registration",
  );
  const screenshot = sourceRegion(
    tools,
    "createScreenshotTool(remoteBoxResourceAccessor, {",
    "\n  if (!host.isSubagentRunner && host.remoteBoxHasDesktop && host.getRemoteBoxAvailable() && host.boxHandoff",
    "Screenshot tool registration",
  );
  for (const [label, registration] of [
    ["Computer", computer],
    ["Screenshot", screenshot],
  ]) {
    const persistImage = registration.indexOf(
      "getPersistImage: () => host.persistImage",
    );
    const seatKey = registration.indexOf("seatKey: host.resolveBoxId(),");
    assertPatchInvariant(
      persistImage >= 0 && seatKey > persistImage,
      `${label} receives the stable current bot id at its tool boundary`,
    );
    assertPatchInvariant(
      registration.split("seatKey: host.resolveBoxId(),").length - 1 === 1,
      `${label} receives exactly one employee browser-seat key`,
    );
  }
  assertPatchInvariant(
    tools.split("seatKey: host.resolveBoxId(),").length - 1 === 2,
    "only the Computer and Screenshot registrations receive employee browser-seat keys",
  );
  for (const marker of [
    'const directLocalComputerOffered = process.env.GROK_BOT_USE_LOCAL_COMPUTER === "1" && host.remoteBoxHasDesktop && host.getRemoteBoxAvailable();',
    "Use Computer directly for browser and desktop work",
    "A denied Shell call does not mean browser access is blocked",
    "real Computer approval card",
  ]) {
    assertPatchInvariant(
      hostSource.includes(marker),
      `local direct-computer guidance retains ${marker}`,
    );
  }
}

function verifyComputerResultEvidenceSource(hostSource) {
  if (SUPPORTED.version === "0.24.0") {
    const describeOutcome = sourceRegion(
      hostSource,
      "function fYa(t, e)",
      "\nfunction cio",
      "0.24 Computer result summary",
    );
    assertPatchInvariant(
      describeOutcome.includes("n.log != null && n.log.length > 0 && r.push(n.log)") &&
        hostSource.includes('process.env.GROK_BOT_WINDOWS_COMPUTER_BRIDGE ? "image/png" : "image/webp"'),
      "0.24 Computer result text and correct screenshot MIME reach the model",
    );
    return;
  }
  const describeOutcome = sourceRegion(
    hostSource,
    "function describeOutcome",
    "\nfunction renderComputerResult",
    "Computer result summary",
  );
  assertPatchInvariant(
    describeOutcome.includes(
      "if (success2.log != null && success2.log.length > 0)",
    ) && describeOutcome.includes("lines2.push(success2.log);"),
    "Computer result text evidence reaches the model beside its screenshot",
  );
}

function verifyParallelGroupDispatchSource(hostSource) {
  if (SUPPORTED.version === "0.24.0") {
    for (const marker of [
      "taskTracker: process.env.GROK_BOT_WINDOWS_COMPUTER_BRIDGE",
      ".groupTaskTracker",
      "this.deps.taskTracker?.begin({",
      "this.deps.taskTracker?.complete(this.deps.groupId, task?.id)",
      "await Promise.all(speakerIds.map(runMember))",
      "for (const memberId of speakerIds) ordered.push(await runMember(memberId))",
      'member.id, "working"',
      'sent.length > 0 ? "complete" : "passed"',
      'member.id, "blocked"',
      "const isWindingDown =",
    ]) assertPatchInvariant(hostSource.includes(marker), `0.24 group orchestration retains ${marker}`);
    assertPatchInvariant(
      /groupId: [A-Za-z_$][\w$]*\.id,\n\s+taskTracker:/.test(hostSource),
      "0.24 group turns bind their live room id to the task tracker",
    );
    return;
  }
  assertPatchInvariant(
    hostSource.includes("groupId: session.id") &&
      hostSource.includes("groupTaskTracker"),
    "group turns receive the local task-tracker bridge",
  );
  assertPatchInvariant(
    hostSource.includes("this.deps.taskTracker?.begin({") &&
      hostSource.includes(
        "this.deps.taskTracker?.complete(this.deps.groupId, task?.id)",
      ),
    "group task lifecycle is recorded from start through completion",
  );
  assertPatchInvariant(
    hostSource.includes("await Promise.all(speakerIds.map(runMember))"),
    "the opening group wave dispatches member work in parallel",
  );
  assertPatchInvariant(
    hostSource.includes("round === 0") &&
      hostSource.includes(
        "for (const memberId of speakerIds) ordered.push(await runMember(memberId));",
      ),
    "later group rounds remain ordered for teammate follow-ups",
  );
  assertPatchInvariant(
    hostSource.includes('"working"') &&
      hostSource.includes('"complete"') &&
      hostSource.includes('"passed"') &&
      hostSource.includes('"blocked"'),
    "each parallel member has an explicit tracker state",
  );
}

function verifyLocalExecComputerIsolationSource(localExecSource) {
  assertPatchInvariant(
    localExecSource.includes(".fromResources(") &&
      (localExecSource.includes("new RegistryResourceAccessor()") ||
        localExecSource.includes("Path is outside the allowed local-exec root")),
    "the local-exec bundle contains its controlled resource manager",
  );
  assertPatchInvariant(
    !localExecSource.includes("computerUseExecutorResource") &&
      !localExecSource.includes("GROK_BOT_WINDOWS_COMPUTER_BRIDGE") &&
      !localExecSource.includes(".createExecutor("),
    "the shared local-exec daemon cannot expose an unscoped computer executor",
  );
}

function verifyHostLocalOnlySource(hostSource) {
  const bootstrap = hostSource.slice(0, 5_000);
  for (const setting of [
    'process.env.GROK_BOT_LOCAL_ONLY = "1";',
    'process.env.SAND_DISABLE_TELEMETRY = "1";',
    'process.env.SAND_DISABLE_ANALYTICS = "1";',
    'process.env.SAND_DISABLE_UPDATES = "1";',
    'process.env.SAND_BACKEND_URL = "http://127.0.0.1:1";',
  ]) {
    assertPatchInvariant(
      bootstrap.includes(setting),
      `host startup pins ${setting}`,
    );
  }
  assertPatchInvariant(
    bootstrap.includes("startViewServer?.()") &&
      bootstrap.includes("GROK_BOT_WINDOWS_COMPUTER_BRIDGE"),
    "host startup retains the local live-view bridge",
  );

  const inference =
    SUPPORTED.version === "0.24.0"
      ? uniqueFunctionRegion(
          hostSource,
          [
            "GROK_BOT_CLIPROXY_BRIDGE",
            "createPromptSession(",
            "is required in the Open Bot build",
          ],
          "0.24 local inference prompt session",
        ).source
      : sourceRegion(
          hostSource,
          "function createCursorInferencePromptSession(options2) {",
          "\nvar PRIVACY_MODE_CACHE_MAX_AGE_MS",
          "local inference prompt session",
        );
  assertPatchInvariant(
    inference.includes("GROK_BOT_CLIPROXY_BRIDGE") &&
      (SUPPORTED.version === "0.24.0"
        ? /require\(bridgePath\)\.createPromptSession\([^,]+,\s*[$A-Za-z_][$\w]*\)/.test(
            inference,
          )
        : inference.includes(
            "require(bridgePath).createPromptSession(options2, imageResizingMiddleware)",
          )) &&
      !inference.includes("getAccessToken"),
    "host inference is exclusively routed through the user-owned local bridge",
  );

  const privacyMarker =
    SUPPORTED.version === "0.24.0"
      ? /if \(process\.env\.GROK_BOT_LOCAL_ONLY === "1"\) return [$A-Za-z_][$\w]*\.NO_TRAINING;/.test(
          hostSource,
        )
      : hostSource.includes(
          'if (process.env.GROK_BOT_LOCAL_ONLY === "1") return PrivacyMode.NO_TRAINING;',
        );
  assertPatchInvariant(privacyMarker, "host vendor-service isolation retains local no-training privacy");
  for (const marker of [
    "recordFollowupClassification: async () => {}",
    SUPPORTED.version === "0.24.0"
      ? 'return process.env.GROK_BOT_LOCAL_ONLY === "1" || s?.skipLabeling === !0 ||'
      : 'if (process.env.GROK_BOT_LOCAL_ONLY === "1" || skipLabeling)',
    'if (process.env.GROK_BOT_LOCAL_ONLY === "1") return { flushPendingUploads: async () => {} };',
    "skillsCatalog: async () => []",
    "Vendor backend RPCs are disabled in Open Bot local-only mode.",
  ]) {
    assertPatchInvariant(
      hostSource.includes(marker),
      `host vendor-service isolation retains ${marker}`,
    );
  }

  const localFeatureMarkers =
    SUPPORTED.version === "0.24.0"
      ? [
          "listAllAutomationDefinitions()",
          "runServerScheduledAutomation({ agentId, automation, runUuid, scheduledForMs })",
          "clearInterval(localRoutineTimer)",
          'process.env.GROK_BOT_USE_LOCAL_COMPUTER === "1" ? w.box : e.api("forever-box").box',
          'isBrowserUseSubagentEnabled: () => process.env.GROK_BOT_USE_LOCAL_COMPUTER === "1" ? false : b.isBrowserUseSubagentEnabled()',
        ]
      : [
          "listAllAutomationDefinitions()",
          "runServerScheduledAutomation({ agentId, automation, runUuid, scheduledForMs })",
          "clearInterval(localRoutineTimer)",
          "manager.ensureSeat(result.agent.id)",
          "manager.closeSeatForKey(args.id)",
          "seatKey: host.resolveBoxId()",
          'const remoteBox = process.env.GROK_BOT_USE_LOCAL_COMPUTER === "1" ? localExec.box',
          'isBrowserUseSubagentEnabled: () => process.env.GROK_BOT_USE_LOCAL_COMPUTER === "1" ? false',
        ];
  for (const marker of localFeatureMarkers) {
    assertPatchInvariant(
      hostSource.includes(marker),
      `host local feature retains ${marker}`,
    );
  }
  verifyBrowserSeatLifecycleSource(hostSource);
  verifyHostComputerSeatRoutingSource(hostSource);
  verifyCoworkerHostBehaviorSource(hostSource);
  verifyParallelGroupDispatchSource(hostSource);
}

function patchRendererComposerIdentitySource(rendererSource) {
  if (SUPPORTED.version === "0.24.0") {
    let text = replaceAllExactInFunction(
      rendererSource,
      ["newChatComposer:", "currentTypingRoomId", "attachmentNotice: s.attachmentNoticeMessage"],
      `m.jsx(
      vYe,
      {
        attachmentNotice:`,
      `m.jsx(
      vYe,
      {
        codexAgentId: n.currentAgentId,
        attachmentNotice:`,
      2,
      "0.24 composer bot identity",
    );
    text = replaceOnceInFunction(
      text,
      ['m.jsx("form"', "isSendingPaused:", "registerControls:"],
      `  const e = be.c(262),
    {
      isSendingPaused: t,`,
      `  const e = be.c(263),
    {
      codexAgentId: OpenBotCodexAgentId,
      isSendingPaused: t,`,
      "0.24 composer identity prop",
    );
    text = replaceOnceInFunction(
      text,
      ['m.jsx("form"', "OpenBotCodexAgentId", "e[261] = nt"],
      `    e[258] !== ba || e[259] !== Do || e[260] !== Ot
      ? ((nt = m.jsx("form", { className: ba, onSubmit: Do, children: Ot })),
        (e[258] = ba),
        (e[259] = Do),
        (e[260] = Ot),
        (e[261] = nt))
      : (nt = e[261]),`,
      `    e[258] !== ba ||
    e[259] !== Do ||
    e[260] !== Ot ||
    e[261] !== OpenBotCodexAgentId
      ? ((nt = m.jsx("form", {
          className: ba,
          "data-codex-agent-id": OpenBotCodexAgentId,
          onSubmit: Do,
          children: Ot,
        })),
        (e[258] = ba),
        (e[259] = Do),
        (e[260] = Ot),
        (e[261] = OpenBotCodexAgentId),
        (e[262] = nt))
      : (nt = e[262]),`,
      "0.24 composer form bot identity",
    );
    return text;
  }
  let text = replaceAllExactInFunction(
    rendererSource,
    [
      "newChatComposer:",
      "heroComposer:",
      "attachmentNotice: t.attachmentNoticeMessage,",
    ],
    "        attachmentNotice: t.attachmentNoticeMessage,",
    "        codexAgentId: n.currentAgentId,\n        attachmentNotice: t.attachmentNoticeMessage,",
    3,
    "composer bot identity",
  );
  text = replaceAllExactInFunction(
    text,
    ['p.jsx("form"', "isSendingPaused: t,"],
    "  const e = he.c(215),",
    "  const e = he.c(216),",
    1,
    "composer memo-cache size",
  );
  text = replaceAllExactInFunction(
    text,
    ['p.jsx("form"', "isSendingPaused: t,"],
    "      isSendingPaused: t,",
    "      isSendingPaused: t,\n      codexAgentId: codexAgentId2,",
    1,
    "composer bot identity prop",
  );
  text = replaceAllExactInFunction(
    text,
    ['p.jsx("form"', "codexAgentId: codexAgentId2,"],
    `    e[211] !== ts || e[212] !== ks || e[213] !== za
      ? (($a = p.jsx("form", { className: ts, onSubmit: ks, children: za })),
        (e[211] = ts),
        (e[212] = ks),
        (e[213] = za),
        (e[214] = $a))
      : ($a = e[214]),`,
    `    e[211] !== ts ||
    e[212] !== ks ||
    e[213] !== za ||
    e[214] !== codexAgentId2
      ? (($a = p.jsx("form", {
          className: ts,
          "data-codex-agent-id": codexAgentId2,
          onSubmit: ks,
          children: za,
        })),
        (e[211] = ts),
        (e[212] = ks),
        (e[213] = za),
        (e[214] = codexAgentId2),
        (e[215] = $a))
      : ($a = e[215]),`,
    1,
    "composer form bot identity",
  );
  return text;
}

function verifyRendererComposerIdentitySource(rendererSource) {
  if (SUPPORTED.version === "0.24.0") {
    const composerOwner = uniqueFunctionRegion(
      rendererSource,
      ["newChatComposer:", "codexAgentId: n.currentAgentId", "currentTypingRoomId"],
      "0.24 composer owner",
    ).source;
    assertPatchInvariant(
      composerOwner.split("codexAgentId: n.currentAgentId").length - 1 === 2,
      "both 0.24 composer surfaces receive the current bot id",
    );
    const composerForm = uniqueFunctionRegion(
      rendererSource,
      ['m.jsx("form"', "OpenBotCodexAgentId", '"data-codex-agent-id"'],
      "0.24 composer form",
    ).source;
    assertPatchInvariant(
      composerForm.includes("const e = be.c(263)") &&
        composerForm.includes("e[261] !== OpenBotCodexAgentId") &&
        composerForm.includes("e[261] = OpenBotCodexAgentId") &&
        composerForm.includes("e[262] = nt") &&
        composerForm.includes("nt = e[262]") &&
        !/\be\[263\]/.test(composerForm),
      "0.24 composer DOM identity and memo cache stay in sync",
    );
    return;
  }
  const composerOwner = uniqueFunctionRegion(
    rendererSource,
    ["newChatComposer:", "heroComposer:", "codexAgentId: n.currentAgentId,"],
    "composer owner",
  ).source;
  assertPatchInvariant(
    composerOwner.split("codexAgentId: n.currentAgentId,").length - 1 === 3,
    "all three composer surfaces receive the current bot id",
  );
  const composerForm = uniqueFunctionRegion(
    rendererSource,
    ['p.jsx("form"', "codexAgentId: codexAgentId2,"],
    "composer form",
  ).source;
  assertPatchInvariant(
    composerForm.includes("const e = he.c(216),"),
    "composer memo cache reserves the added bot-id slot",
  );
  assertPatchInvariant(
    composerForm.includes("codexAgentId: codexAgentId2,") &&
      composerForm.includes('"data-codex-agent-id": codexAgentId2,') &&
      composerForm.includes("e[214] !== codexAgentId2") &&
      composerForm.includes("(e[214] = codexAgentId2)") &&
      composerForm.includes("(e[215] = $a)") &&
      composerForm.includes("($a = e[215])"),
    "composer form memoization and DOM identity stay in sync",
  );
  assertPatchInvariant(
    !/\be\[216\]/.test(composerForm),
    "composer memo cache indices remain within the declared size",
  );
}

function patchRendererIntroductionFailureRecoverySource(rendererSource) {
  if (SUPPORTED.version === "0.24.0") {
    let text = replaceOnceInFunction(
      rendererSource,
      ["pendingAgentCreation:", "clearAwaitingFirstMessage", "creationScreen:"],
      "      pendingAgentCreation: v,\n      closeNewChat: T,",
      "      pendingAgentCreation: v,\n      cancelPendingCreation: OpenBotCancelPendingCreation,\n      closeNewChat: T,",
      "0.24 pending creation cancellation binding",
    );
    text = replaceOnceInFunction(
      text,
      ["OpenBotCancelPendingCreation", "clearAwaitingFirstMessage", "creationScreen:"],
      `    nr(() => {
      for (const Ce of z) fns(Ce) && V.clearAwaitingFirstMessage(Ce.agentId);
    }));`,
      `    nr(() => {
      for (const Ce of z)
        if (fns(Ce)) {
          V.clearAwaitingFirstMessage(Ce.agentId);
          v?.agentId === Ce.agentId && OpenBotCancelPendingCreation();
        }
    }));`,
      "0.24 new-agent introduction failure recovery",
    );
    return text;
  }
  return replaceOnce(
    rendererSource,
    `    Cr(() => {
      for (const Ce of F) BDn(Ce) && W.clearAwaitingFirstMessage(Ce.agentId);
    }));`,
    `    Cr(() => {
      for (const Ce of F)
        if (BDn(Ce)) {
          W.clearAwaitingFirstMessage(Ce.agentId);
          b?.agentId === Ce.agentId && W.cancelCreation();
        }
    }));`,
    "new-agent introduction failure recovery",
  );
}

function verifyRendererIntroductionFailureRecoverySource(rendererSource) {
  if (SUPPORTED.version === "0.24.0") {
    const region = uniqueFunctionRegion(
      rendererSource,
      ["OpenBotCancelPendingCreation", "clearAwaitingFirstMessage", "creationScreen:"],
      "0.24 introduction failure recovery",
    ).source;
    assertPatchInvariant(
      region.includes("cancelPendingCreation: OpenBotCancelPendingCreation") &&
        region.includes("V.clearAwaitingFirstMessage(Ce.agentId)") &&
        region.includes("v?.agentId === Ce.agentId && OpenBotCancelPendingCreation()") &&
        !region.includes("fns(Ce) && V.clearAwaitingFirstMessage(Ce.agentId)"),
      "a 0.24 introduction failure clears only its matching pending creation",
    );
    return;
  }
  assertPatchInvariant(
    rendererSource.includes(
      "b?.agentId === Ce.agentId && W.cancelCreation();",
    ) &&
      rendererSource.includes("W.clearAwaitingFirstMessage(Ce.agentId);") &&
      !rendererSource.includes(
        "BDn(Ce) && W.clearAwaitingFirstMessage(Ce.agentId);",
      ),
    "an introduction failure clears only its matching pending creation",
  );
}

function patchSettingsViewSource(settingsSource) {
  if (SUPPORTED.version === "0.24.0") {
    const localGeneral = `function Us(){let s=D("sand-settings-general","sand-9f619 sand-78zum5 sand-dt5ytf sand-3qzy4x");return l.jsx(os,{children:l.jsx("div",{className:s,children:null})})}`;
    return replaceFunction(
      settingsSource,
      ['"sand-settings-general"', "cursorAuth", "children: [h, n, c, m, o, p, y, d]"],
      localGeneral,
      "0.24 general settings shell",
    );
  }
  const localGeneral = `function Sa(s) {
  const { auth: t } = s;
  return a.jsxs("div", {
    className: k(
      "sand-settings-general",
      "sand-9f619 sand-78zum5 sand-dt5ytf sand-3qzy4x",
    ),
    children: [
      a.jsx(re, { title: "Account", children: a.jsx(Vs, { auth: t }) }),
      a.jsx(pa, {}),
    ],
  });
}`;
  return replaceFunction(
    settingsSource,
    [
      '"sand-settings-general"',
      'title: "Account"',
      "children: [d, l, r, i, o]",
    ],
    localGeneral,
    "general settings cards",
  );
}

function verifySettingsViewSource(settingsSource) {
  if (SUPPORTED.version === "0.24.0") {
    const general = uniqueFunctionRegion(
      settingsSource,
      ['"sand-settings-general"', "children:null"],
      "0.24 general settings shell",
    ).source;
    assertPatchInvariant(
      general.includes("l.jsx(os,") &&
        !general.includes("cursorAuth") &&
        !general.includes("sand-account-card"),
      "0.24 general settings expose only the local Open Bot settings mount",
    );
    return;
  }
  const general = uniqueFunctionRegion(
    settingsSource,
    ['"sand-settings-general"', 'title: "Account"'],
    "general settings cards",
  ).source;
  assertPatchInvariant(
    general.includes('title: "Account"') &&
      general.includes("a.jsx(pa, {})") &&
      !general.includes("a.jsx(oa, {})") &&
      !general.includes("a.jsx(va, {})"),
    "general settings retain only account and appearance before local controls are injected",
  );
}

function verifyRendererLocalOnlySource(rendererSource) {
  const onboarding = uniqueFunctionRegion(
    rendererSource,
    ["The vendor sign-in gates xAI services", 'gate: "shell"', "countAgents()"],
    "local onboarding gate",
  ).source;
  assertPatchInvariant(
    onboarding.includes("markOnboardingSeen()") &&
      !onboarding.includes("isSignedIn()"),
    "onboarding enters the genuine workspace without a vendor session",
  );
  assertPatchInvariant(
    rendererSource.includes("noteSignedOut: () => {}") &&
      rendererSource.includes("forceOnboarding: () => {}"),
    "vendor auth transitions cannot force onboarding",
  );
  if (SUPPORTED.version === "0.24.0") {
    const shell = uniqueFunctionRegion(
      rendererSource,
      ["Open Bot local workspace shell", "onboardingRunId"],
      "0.24 local workspace shell",
    ).source;
    assertPatchInvariant(
      !/children:\s*[$A-Za-z_][$\w]*\s*===\s*"onboarding"\s*\?/.test(shell),
      "0.24 workspace shell no longer renders the vendor onboarding branch",
    );
    const pauseGate = uniqueFunctionRegion(
      rendererSource,
      ["sand_client_pause belongs to vendor computer setup", "return false;"],
      "0.24 local computer setup bypass",
    ).source;
    assertPatchInvariant(
      !pauseGate.includes("featureGates"),
      "0.24 vendor computer setup gate is bypassed",
    );
    const pluginSidebar = uniqueFunctionRegion(
      rendererSource,
      ["sand-agents-sidebar__plugins-entry", '"Connected apps"'],
      "0.24 connected apps sidebar entry",
    ).source;
    assertPatchInvariant(
      pluginSidebar.includes("globalThis.OpenBotConnectedApps?.open?.()") &&
        !pluginSidebar.includes("onClick: t"),
      "0.24 sidebar opens only the local connected-apps experience",
    );
    const pluginCommands = uniqueFunctionRegion(
      rendererSource,
      ['id: "overlay:plugins"', 'label: "Connected apps"', "composerActions:"],
      "0.24 command palette",
    ).source;
    assertPatchInvariant(
      pluginCommands.includes("globalThis.OpenBotConnectedApps?.open?.()"),
      "0.24 command palette routes Connected apps locally",
    );
    const preview = uniqueFunctionRegion(
      rendererSource,
      ["sand-computer-preview__frame", "GBLiveSeat", 'aspectRatio: "1280 / 800"'],
      "0.24 local computer preview",
    ).source;
    assertPatchInvariant(
      preview.split("GBLiveSeat").length - 1 >= 1 &&
        /return[\s\S]{0,500}?([$A-Za-z_][$\w]*)\.jsxs[\s\S]*children:\s*\[\1\.jsx\(GBLiveSeat/.test(
          preview,
        ),
      "0.24 computer preview renders the local browser seat with its React runtime",
    );
    const handoffPublisher = uniqueFunctionRegion(
      rendererSource,
      ["function zKn", "sJn(t", "handBack", "dismiss"],
      "0.24 computer handoff publisher",
    ).source;
    assertPatchInvariant(
      handoffPublisher.includes("openBox: GBOpenComputer") &&
        !handoffPublisher.includes("openBox: n.openBox"),
      "0.24 handoff cards open the current Open Bot seat",
    );
    const settingsNav = sourceRegion(
      rendererSource,
      "const $ts = [",
      "];\nfunction",
      "0.24 settings navigation",
    );
    assertPatchInvariant(
      settingsNav.includes('id: "general"') &&
        !settingsNav.includes('id: "usage"') &&
        !settingsNav.includes('id: "beta"'),
      "0.24 settings navigation exposes only local-safe General",
    );
    return;
  }
  assertPatchInvariant(
    rendererSource.includes("children: p.jsx(Gzn, {})") &&
      rendererSource.includes(
        "Renderer Sentry is disabled in the Open Bot local-only build",
      ) &&
      !rendererSource.includes("tBn();"),
    "workspace shell is direct and renderer Sentry stays disabled",
  );
  const pauseGate = uniqueFunctionRegion(
    rendererSource,
    ["sand_client_pause belongs to vendor computer setup", "return false;"],
    "local computer setup bypass",
  ).source;
  assertPatchInvariant(
    !pauseGate.includes("featureGates"),
    "vendor computer setup gate is bypassed",
  );
  const pluginSidebar = uniqueFunctionRegion(
    rendererSource,
    ["sand-agents-sidebar__plugins-entry", '"Connected apps"'],
    "connected apps sidebar entry",
  ).source;
  assertPatchInvariant(
    pluginSidebar.includes("globalThis.OpenBotConnectedApps?.open?.()") &&
      !pluginSidebar.includes("onClick:t"),
    "stock sidebar entry opens only the local connected-apps experience",
  );
  const pluginCommands = uniqueFunctionRegion(
    rendererSource,
    ['label: "Jump to"', "composerActions:"],
    "command palette",
  ).source;
  assertPatchInvariant(
    !pluginCommands.includes('id: "overlay:plugins"'),
    "vendor plugin command is disabled",
  );
  assertPatchInvariant(
    !rendererSource.includes("Rme.open(Uf.plugins(") &&
      !rendererSource.includes('id: "sand.openTools"') &&
      !rendererSource.includes('id: "sand.openWorkflows"') &&
      !rendererSource.includes('hotkey: "mod+shift+m"') &&
      !rendererSource.includes('hotkey: "mod+shift+w"') &&
      !rendererSource.includes("run: uSe"),
    "vendor plugin overlays have no reachable global action, shortcut, or opener",
  );
  const preview = uniqueFunctionRegion(
    rendererSource,
    ["sand-computer-preview__frame", "GBLiveSeat", 'aspectRatio: "1280 / 800"'],
    "local computer preview",
  ).source;
  assertPatchInvariant(
    !preview.includes("p.jsx(dbn"),
    "computer preview renders only the local browser seat",
  );
  const handoffPublisher = uniqueFunctionRegion(
    rendererSource,
    ["function QOn", "jbn(t", "handBack", "dismiss"],
    "computer handoff publisher",
  ).source;
  assertPatchInvariant(
    handoffPublisher.includes("openBox: GBOpenComputer") &&
      !handoffPublisher.includes("openBox: n.openBox"),
    "computer handoff cards open the current Open Bot seat instead of the stock cloud box",
  );
  assertPatchInvariant(
    rendererSource.includes(
      'const wDn = [{ id: "general", label: "General", icon: "settings-gear" }];',
    ),
    "stock settings navigation exposes only the local-safe General section",
  );
  const pane = uniqueFunctionRegion(
    rendererSource,
    [
      "S.useSyncExternalStore(EDn",
      "windowWidth: window.innerWidth",
      "paneWidth: u",
    ],
    "local live pane",
  ).source;
  assertPatchInvariant(
    pane.includes(") || !0,"),
    "local live pane remains available at narrow widths",
  );
}

function verifyRendererRuntimeBindingsSource(rendererSource) {
  if (SUPPORTED.version === "0.24.0") {
    const palette = uniqueFunctionRegion(
      rendererSource,
      ['id: "overlay:plugins"', 'label: "Connected apps"', "OpenBotConnectedApps?.open?.()"],
      "0.24 command palette",
    ).source;
    assertPatchInvariant(
      palette.split("OpenBotConnectedApps?.open?.()").length - 1 === 1 &&
        !palette.includes('label: ke._({ id: "ohUJJM" })'),
      "0.24 command palette retains one local Connected apps action",
    );
    const onboarding = uniqueFunctionRegion(
      rendererSource,
      ["The vendor sign-in gates xAI services", 'gate: "shell"', "countAgents()"],
      "0.24 onboarding gate binding",
    ).source;
    assertPatchInvariant(
      onboarding.includes("markOnboardingSeen()") &&
        !onboarding.includes("isSignedIn()"),
      "0.24 workspace shell retains its local onboarding gate binding",
    );
    return;
  }
  const orgDeclarations =
    rendererSource.match(
      /^const FRn = Dme\(\)\.actions,\r?\n  RWe = na\.orgChart;$/gm,
    ) ?? [];
  const orgActionUses = rendererSource.match(/\bRWe\b/g) ?? [];
  const paletteUses = rendererSource.match(/\bFRn\b/g) ?? [];
  assertPatchInvariant(
    orgDeclarations.length === 1 &&
      orgActionUses.length === 3 &&
      paletteUses.length === 2,
    "renderer command palette retains the FRn/RWe declarations used by its org-chart action",
  );

  const onboardingDeclarations =
    rendererSource.match(/^async function hUn\s*\(/gm) ?? [];
  const onboardingCalls = rendererSource.match(/\bhUn\s*\(\{/g) ?? [];
  assertPatchInvariant(
    onboardingDeclarations.length === 1 && onboardingCalls.length === 1,
    "renderer onboarding gate retains the hUn declaration used by the workspace shell",
  );
}

function collectBindingNames(node, names) {
  if (node == null || typeof node !== "object") return;
  if (Array.isArray(node)) {
    for (const child of node) collectBindingNames(child, names);
    return;
  }

  if (node.type === "VariableDeclarator") collectPatternNames(node.id, names);
  if (
    node.type === "FunctionDeclaration" ||
    node.type === "FunctionExpression" ||
    node.type === "ArrowFunctionExpression"
  ) {
    collectPatternNames(node.id, names);
    for (const parameter of node.params ?? [])
      collectPatternNames(parameter, names);
  }
  if (node.type === "CatchClause") collectPatternNames(node.param, names);
  if (node.type === "ClassDeclaration" || node.type === "ClassExpression")
    collectPatternNames(node.id, names);

  for (const [key, child] of Object.entries(node)) {
    if (["type", "start", "end", "loc", "extra"].includes(key)) continue;
    collectBindingNames(child, names);
  }
}

function collectPatternNames(pattern, names) {
  if (pattern == null || typeof pattern !== "object") return;
  if (pattern.type === "Identifier") {
    names.add(pattern.name);
    return;
  }
  if (pattern.type === "RestElement") {
    collectPatternNames(pattern.argument, names);
    return;
  }
  if (pattern.type === "AssignmentPattern") {
    collectPatternNames(pattern.left, names);
    return;
  }
  if (pattern.type === "ArrayPattern") {
    for (const element of pattern.elements ?? [])
      collectPatternNames(element, names);
    return;
  }
  if (pattern.type === "ObjectPattern") {
    for (const property of pattern.properties ?? []) {
      if (property.type === "RestElement")
        collectPatternNames(property.argument, names);
      else collectPatternNames(property.value, names);
    }
  }
}

function verifyLiveSeatAliasIsolationSource(rendererSource) {
  const component = uniqueFunctionRegion(
    rendererSource,
    ["function GBLiveSeat", 'role: o ? "dialog" : "application"', "onPointerMove:"],
    "transformed live-seat component",
  ).source;
  const parsed = babelParser.parse(component);
  const bindings = new Set();
  collectBindingNames(parsed.program.body[0], bindings);
  assertPatchInvariant(
    !bindings.has("S") && !bindings.has("p") && !bindings.has("GBJsxRuntime"),
    "transformed live-seat component cannot shadow renderer aliases",
  );
  const preview = uniqueFunctionRegion(
    rendererSource,
    ["sand-computer-preview__frame", "isStatusUnavailable", "subjectLabel"],
    "computer preview JSX runtime",
  ).source;
  const jsxRuntime = preview.match(
    /return[\s\S]{0,500}?([$A-Za-z_][$\w]*)\.jsxs\("div"/,
  )?.[1];
  assertPatchInvariant(
    jsxRuntime != null &&
      rendererSource.includes(`const GBJsxRuntime = ${jsxRuntime};`) &&
      component.includes("GBJsxRuntime.jsx(") &&
      !/\bh\.(?:jsx|jsxs)\(/.test(component),
    "transformed live-seat component uses the renderer JSX runtime",
  );
}

function verifyLocalAuthIsolationSources(mainSource, rendererSource) {
  const bootstrap = mainSource.slice(0, 12_000);
  const handoffCall = bootstrap.indexOf("handOffDirectCodexBotLaunch();");
  const localOnlyAssignment = bootstrap.indexOf(
    'process.env.GROK_BOT_LOCAL_ONLY = "1";',
  );
  assertPatchInvariant(
    bootstrap.includes("function handOffDirectCodexBotLaunch()"),
    "desktop startup defines the direct-launch handoff",
  );
  assertPatchInvariant(
    handoffCall >= 0 && handoffCall < localOnlyAssignment,
    "direct-launch handoff runs before local-only desktop startup",
  );
  const wrappedLaunchSource = sourceRegion(
    bootstrap,
    "function isCodexBotWrappedLaunchEnvironment() {",
    "\nfunction handOffDirectCodexBotLaunch() {",
    "verified wrapped-launch environment",
  );
  for (const marker of [
    "CODEX_BOT_STATE_ROOT",
    "SAND_HOST_GATEWAY_URL",
    'require("node:path").win32.isAbsolute(stateRoot)',
    'const prefix = "http://127.0.0.1:";',
    "descriptor.startsWith(prefix)",
    "/^[1-9][0-9]{0,4}$/.test(portText)",
    "port > 65535",
    "const url = new URL(descriptor);",
    'url.protocol === "http:"',
    'url.hostname === "127.0.0.1"',
    'url.username === ""',
    'url.password === ""',
    'url.pathname === "/"',
    'url.search === ""',
    'url.hash === ""',
    "url.port === String(port)",
  ]) {
    assertPatchInvariant(
      wrappedLaunchSource.includes(marker),
      `wrapped-launch environment strictly validates ${marker}`,
    );
  }
  const handoffSource = sourceRegion(
    bootstrap,
    "function handOffDirectCodexBotLaunch() {",
    "\nhandOffDirectCodexBotLaunch();",
    "direct-launch handoff",
  );
  assertPatchInvariant(
    handoffSource.includes(
      'path.join(installRoot, "tools", "runtime", "Launch-Codex-Bot.ps1")',
    ),
    "direct launch resolves the installed local runtime launcher",
  );
  assertPatchInvariant(
    handoffSource.includes(
      'path.join(systemRoot, "System32", "WindowsPowerShell", "v1.0", "powershell.exe")',
    ),
    "direct launch resolves PowerShell beneath the absolute SystemRoot",
  );
  assertPatchInvariant(
    handoffSource.includes('require("node:child_process").spawnSync(') &&
      handoffSource.includes("windowsHide: true") &&
      handoffSource.includes('stdio: "ignore"'),
    "direct-launch handoff synchronously waits for a hidden launcher",
  );
  assertPatchInvariant(
    !handoffSource.includes("detached: true") &&
      !handoffSource.includes(".unref()"),
    "direct-launch handoff cannot abandon a child that Windows may tear down",
  );
  assertPatchInvariant(
    handoffSource.includes(
      "if (launcherResult.error) throw launcherResult.error;",
    ) &&
      handoffSource.includes("if (launcherResult.signal)") &&
      handoffSource.includes("if (!Number.isInteger(launcherResult.status))") &&
      handoffSource.includes("if (launcherResult.status !== 0)"),
    "direct-launch handoff validates synchronous launcher completion",
  );
  assertPatchInvariant(
    handoffSource.includes("if (isCodexBotWrappedLaunchEnvironment()) return;"),
    "only a strictly verified local wrapper environment bypasses direct-launch handoff",
  );
  const gatewayMode = uniqueFunctionRegion(
    mainSource,
    ["function isCodexLocalGatewayMode", "isCodexBotWrappedLaunchEnvironment"],
    "local gateway mode predicate",
  ).source;
  assertPatchInvariant(
    gatewayMode.includes("return isCodexBotWrappedLaunchEnvironment();") &&
      !gatewayMode.includes("new URL("),
    "desktop account wiring shares the strict wrapped-launch predicate",
  );
  assertPatchInvariant(
    bootstrap.includes("showCodexBotLocalOnlyLaunchError") &&
      bootstrap.includes("process.exit(1)"),
    "a missing or failed launcher stops with a local-only error",
  );

  const mainAuthRegion = uniqueFunctionRegion(
    mainSource,
    SUPPORTED.version === "0.24.0"
      ? [
          "getSandAccessFresh: access",
          "getAuthStatus: async",
          "Vendor account services are disabled in Open Bot local-only mode.",
        ]
      : [
          "function createCursorAccountEdgePort",
          "Vendor account services are disabled in Open Bot local-only mode.",
        ],
    "desktop account edge",
  ).source;
  const localGuard = mainAuthRegion.indexOf(
    'if (process.env.GROK_BOT_LOCAL_ONLY === "1") {',
  );
  const serviceIndex =
    SUPPORTED.version === "0.24.0"
      ? mainAuthRegion.indexOf("ensureCursorAuthService", localGuard)
      : mainAuthRegion.indexOf(
          "const { ensureCursorAuthService: ensureCursorAuthService2 } = deps;",
        );
  const firstServiceIndex = mainAuthRegion.indexOf("ensureCursorAuthService");
  assertPatchInvariant(
    localGuard >= 0 &&
      serviceIndex > localGuard &&
      (firstServiceIndex < 0 || firstServiceIndex > localGuard),
    "local account edge short-circuits before vendor auth service access",
  );
  const localAccountPort = mainAuthRegion.slice(localGuard, serviceIndex);
  for (const method of [
    "getAuthStatus",
    "login",
    "addAccount",
    "switchAccount",
    "listAccounts",
    "cancelLogin",
    "logout",
    "getSandAccess",
    "getSandAccessFresh",
    "getMachines",
    "updateMachineLabel",
  ]) {
    assertPatchInvariant(
      localAccountPort.includes(
        SUPPORTED.version === "0.24.0" &&
          (method === "getSandAccess" || method === "getSandAccessFresh")
          ? `${method}: access`
          : `${method}: async`,
      ),
      `local account edge implements ${method}`,
    );
  }
  assertPatchInvariant(
    (SUPPORTED.version === "0.24.0"
      ? localAccountPort.includes('state: "granted"') &&
        localAccountPort.includes('reason: "none"')
      : localAccountPort.includes('return { state: "granted", reason: "none" };')) &&
      !localAccountPort.includes("ensureCursorAuthService"),
    "local account edge grants local inference without reaching vendor auth",
  );

  const authOpenExternal =
    SUPPORTED.version === "0.24.0"
      ? (() => {
          const settlement = mainSource.lastIndexOf("reportSessionSettlement:");
          const guard = mainSource.lastIndexOf(
            'if (process.env.GROK_BOT_LOCAL_ONLY === "1") return;',
            settlement,
          );
          const start = mainSource.lastIndexOf("\nfunction ", guard);
          assertPatchInvariant(
            settlement >= 0 && guard >= 0 && start >= 0 && guard < settlement,
            "auth browser launch is guarded in local-only mode",
          );
          return mainSource.slice(start, settlement + "reportSessionSettlement:".length);
        })()
      : sourceRegion(
          mainSource,
          "var cursorAuthWiring = createCursorAuthWiring({",
          "var { ensureCursorAuthService } = cursorAuthWiring;",
          "desktop auth wiring",
        );
  const openExternalGuard = authOpenExternal.indexOf(
    'if (process.env.GROK_BOT_LOCAL_ONLY === "1") return;',
  );
  const shellOpenExternal =
    SUPPORTED.version === "0.24.0"
      ? authOpenExternal.indexOf(".shell.openExternal(")
      : authOpenExternal.indexOf("shell.openExternal(url3)");
  assertPatchInvariant(
    openExternalGuard >= 0,
    "auth browser launch is guarded in local-only mode",
  );
  assertPatchInvariant(
    shellOpenExternal >= 0 && openExternalGuard < shellOpenExternal,
    "auth browser guard runs before shell.openExternal",
  );

  const rendererAuthRegion = uniqueFunctionRegion(
    rendererSource,
    [
      "async getCursorAuthStatus(t)",
      "async loginCursor(t)",
      "async cancelCursorLogin(t)",
      "async logoutCursor(t)",
    ],
    "renderer auth adapter",
  ).source;
  const rendererMethods = [
    "getCursorAuthStatus",
    "loginCursor",
    "addCursorAccount",
    "switchCursorAccount",
    "cancelCursorLogin",
    "logoutCursor",
  ];
  for (const method of rendererMethods) {
    const methodStart = rendererAuthRegion.indexOf(`async ${method}(`);
    const nextMethod = rendererAuthRegion.indexOf(
      "\n    async ",
      methodStart + 1,
    );
    assertPatchInvariant(
      methodStart >= 0,
      `renderer ${method} method is present`,
    );
    const methodSource = rendererAuthRegion.slice(
      methodStart,
      nextMethod < 0 ? rendererAuthRegion.length : nextMethod,
    );
    assertPatchInvariant(
      methodSource.includes("return codexLocalAuthIdentity();"),
      `renderer ${method} returns the synthetic local identity`,
    );
  }
  assertPatchInvariant(
    !/\be\.(?:login|logout|cancelLogin)\s*\(/.test(rendererAuthRegion),
    "renderer auth adapter cannot invoke vendor login, logout, or cancellation",
  );
  assertPatchInvariant(
    mainSource.includes("function codexLocalAuthIdentity()") &&
      rendererSource.includes("function codexLocalAuthIdentity()"),
    "both processes define the synthetic local identity",
  );
  assertPatchInvariant(
    !rendererAuthRegion.includes("n.cursorAccount") &&
      rendererAuthRegion.includes("async listCursorAccounts(t)") &&
      rendererAuthRegion.includes("async getSandMachines(t)") &&
      rendererAuthRegion.includes("async updateSandMachineLabel(t, s)") &&
      rendererAuthRegion.includes("async getCursorAvatar(t)") &&
      rendererAuthRegion.includes("async getCursorWeeklyUsage(t)") &&
      rendererAuthRegion.includes("async getCursorPrivacyModeEnabled(t)") &&
      rendererAuthRegion.includes("async getSandAccessFresh(t)") &&
      rendererAuthRegion.includes(
        'return { state: "granted", reason: "none" };',
      ),
    "renderer account edge cannot reach vendor auth, access, profile, or usage services",
  );
  verifyRendererLocalOnlySource(rendererSource);
}

function resolveRendererAssetPaths(root) {
  const rendererRoot = path.join(root, "dist", "renderer");
  const htmlFile = path.join(rendererRoot, "index.html");
  const html = fs.readFileSync(htmlFile, "utf8");
  const entryMatches = [...html.matchAll(/src="\.\/assets\/([^"?]+\.js)"/g)];
  if (entryMatches.length !== 1)
    throw new Error(
      `Expected one renderer entry script, found ${entryMatches.length}`,
    );
  const assetsRoot = path.join(rendererRoot, "assets");
  const entryFile = path.join(assetsRoot, entryMatches[0][1]);
  if (!fs.existsSync(entryFile))
    throw new Error(`Renderer entry asset is missing: ${entryMatches[0][1]}`);
  const settingsCandidates = fs
    .readdirSync(assetsRoot)
    .filter((name) => name.endsWith(".js"))
    .map((name) => path.join(assetsRoot, name))
    .filter((file) => {
      const source = fs.readFileSync(file, "utf8");
      return SUPPORTED.version === "0.24.0"
        ? source.includes("sand-settings-general") &&
            (source.includes('anchorId:"hardware-acceleration"') ||
              source.includes("children:null")) &&
            (source.includes("export{") || source.includes("export {"))
        : source.includes("sand-settings-general") &&
            source.includes("SettingsModal");
    });
  if (settingsCandidates.length !== 1) {
    throw new Error(
      `Expected one renderer settings module, found ${settingsCandidates.length}`,
    );
  }
  return { htmlFile, entryFile, settingsFile: settingsCandidates[0] };
}

function verifyLocalAuthIsolation(root) {
  const rendererAssets = resolveRendererAssetPaths(root);
  verifyLocalAuthIsolationSources(
    fs.readFileSync(
      path.join(root, "dist", "electron-main", "main.cjs"),
      "utf8",
    ),
    fs.readFileSync(rendererAssets.entryFile, "utf8"),
  );
  const hostSource = fs.readFileSync(
    path.join(root, "dist", "host", "host-main.cjs"),
    "utf8",
  );
  verifyLocalExecComputerIsolationSource(
    fs.readFileSync(
      path.join(root, "dist", "local-exec-daemon", "main.cjs"),
      "utf8",
    ),
  );
  verifyHostAgentIdentitySource(hostSource);
  verifyHostLocalOnlySource(hostSource);
  verifyRendererComposerIdentitySource(
    fs.readFileSync(rendererAssets.entryFile, "utf8"),
  );
  verifySettingsViewSource(
    fs.readFileSync(rendererAssets.settingsFile, "utf8"),
  );
}

function verifyPatchedJavaScriptSyntax(root) {
  const rendererAssets = resolveRendererAssetPaths(root);
  const files = [
    path.join(root, "dist", "electron-main", "main.cjs"),
    path.join(root, "dist", "host", "host-main.cjs"),
    path.join(root, "dist", "local-exec-daemon", "main.cjs"),
    rendererAssets.entryFile,
    rendererAssets.settingsFile,
  ];
  for (const file of files) {
    const result = childProcess.spawnSync(process.execPath, ["--check", file], {
      encoding: "utf8",
      windowsHide: true,
    });
    if (result.status !== 0) {
      const detail = String(result.stderr || result.stdout || "syntax check failed")
        .trim()
        .slice(0, 2000);
      throw new Error(
        `Patched JavaScript syntax check failed for ${path.relative(root, file)}: ${detail}`,
      );
    }
  }
}

function walk(directory, visitor) {
  for (const entry of fs.readdirSync(directory, { withFileTypes: true })) {
    const file = path.join(directory, entry.name);
    if (entry.isDirectory()) walk(file, visitor);
    else if (entry.isFile()) visitor(file);
  }
}

function applyBranding(root) {
  const extensions = new Set([".js", ".cjs", ".mjs", ".json", ".html", ".css"]);
  const replacements = [
    ["Grok Bot", "Open Bot"],
    ["grok bot", "codex bot"],
    ["X-Grok-Seat-Token", "X-Codex-Seat-Token"],
    ["Sign In with Cursor", "Sign in with Codex"],
    ["Sign in to Cursor", "Sign in with Codex"],
    ["Signed in to Cursor", "Signed in to Codex"],
    ["Cursor account", "Codex account"],
    ["Cursor Account", "Codex Account"],
  ];
  walk(root, (file) => {
    if (
      !extensions.has(path.extname(file).toLowerCase()) ||
      file.endsWith("codex-ui.js")
    )
      return;
    let text = fs.readFileSync(file, "utf8");
    const before = text;
    for (const [search, replacement] of replacements)
      text = text.split(search).join(replacement);
    if (text !== before) fs.writeFileSync(file, text, "utf8");
  });
}

function patchPackage(root) {
  const file = path.join(root, "package.json");
  const packageJson = readJson(file);
  if (packageJson.version !== SUPPORTED.version)
    throw new Error(`Unsupported Grok Bot version ${packageJson.version}`);
  packageJson.productName = "Open Bot";
  packageJson.description = "Codex-powered digital coworker";
  packageJson.author = "Open Bot community build";
  packageJson.homepage = "https://github.com/LimonLimez/Open-Bot";
  writeText(file, `${JSON.stringify(packageJson, null, 2)}\n`);
}

function patchExperimentIsolationSource(text, label = "desktop") {
  const diagnostic = 'kind: "bootstrap_cache_hydrate_failed"';
  const diagnosticIndex = text.indexOf(diagnostic);
  if (diagnosticIndex < 0 || text.indexOf(diagnostic, diagnosticIndex + 1) >= 0)
    throw new Error(`Patch anchor not found or not unique: ${label} experiment class`);

  const startMatches = [...text.slice(0, diagnosticIndex).matchAll(/\n(\s*)start\(\) \{\n/g)];
  const start = startMatches.at(-1);
  const startIndex = start?.index ?? -1;
  if (!start || startIndex < 0 || diagnosticIndex - startIndex > 5000)
    throw new Error(`Patch anchor not found: ${label} experiment startup isolation`);
  const methodIndent = start[1];
  const bodyIndent = `${methodIndent}  `;
  const startAnchor = start[0];
  const startupGuard =
    `${bodyIndent}if (process.env.GROK_BOT_LOCAL_ONLY === "1") {\n` +
    `${bodyIndent}  this.refreshSnapshot();\n` +
    `${bodyIndent}  return;\n` +
    `${bodyIndent}}\n`;
  const startBodyIndex = startIndex + startAnchor.length;
  text = text.slice(0, startBodyIndex) + startupGuard + text.slice(startBodyIndex);

  const refreshSearchStart = diagnosticIndex + startupGuard.length;
  const refreshMatch = new RegExp(`\\n${methodIndent}refresh\\([^\\n)]*\\) \\{\\n`, "g");
  refreshMatch.lastIndex = refreshSearchStart;
  const refresh = refreshMatch.exec(text);
  if (!refresh || refresh.index - refreshSearchStart > 30000)
    throw new Error(`Patch anchor not found: ${label} experiment refresh isolation`);
  const refreshBodyIndex = refresh.index + refresh[0].length;
  const refreshGuard =
    `${bodyIndent}if (process.env.GROK_BOT_LOCAL_ONLY === "1") return Promise.resolve();\n`;
  text =
    text.slice(0, refreshBodyIndex) + refreshGuard + text.slice(refreshBodyIndex);

  return text;
}

function patchInferenceIsolationSource(text, label = "desktop") {
  const privacyAnchor = ".methods.getUserPrivacyMode.name";
  const privacyIndex = text.indexOf(privacyAnchor);
  if (privacyIndex < 0 || text.indexOf(privacyAnchor, privacyIndex + 1) >= 0)
    throw new Error(`Patch anchor not found or not unique: ${label} inference interceptor`);
  const interceptorAnchor = " => async (";
  const interceptorIndex = text.lastIndexOf(interceptorAnchor, privacyIndex);
  if (interceptorIndex < 0 || privacyIndex - interceptorIndex > 3000)
    throw new Error(`Patch anchor not found: ${label} vendor backend isolation`);
  const bodyIndex = text.indexOf(") => {\n", interceptorIndex);
  if (bodyIndex < 0 || bodyIndex > privacyIndex)
    throw new Error(`Patch anchor not found: ${label} vendor backend isolation body`);
  const insertionIndex = bodyIndex + ") => {\n".length;
  const guard =
    '    if (process.env.GROK_BOT_LOCAL_ONLY === "1") {\n' +
    '      throw new Error("Vendor backend RPCs are disabled in Open Bot local-only mode.");\n' +
    "    }\n";
  return text.slice(0, insertionIndex) + guard + text.slice(insertionIndex);
}

function patchVendorAuthIsolationSource(text, label = "desktop") {
  const tokenAnchor = "      async getValidAccessToken(";
  const tokenIndex = text.indexOf(tokenAnchor);
  if (tokenIndex < 0 || text.indexOf(tokenAnchor, tokenIndex + 1) >= 0)
    throw new Error(`Patch anchor not found or not unique: ${label} vendor token isolation`);
  const tokenBodyIndex = text.indexOf(" {\n", tokenIndex);
  if (tokenBodyIndex < 0 || tokenBodyIndex - tokenIndex > 200)
    throw new Error(`Patch anchor not found: ${label} vendor token isolation body`);
  const tokenRegion = text.slice(tokenBodyIndex, tokenBodyIndex + 2000);
  const requiredError = tokenRegion.match(
    /credentialUseRevoked\) throw new ([A-Za-z_$][\w$]*)\(\);/,
  );
  if (!requiredError)
    throw new Error(`Patch anchor not found: ${label} sign-in-required error`);
  const guard =
    `        if (process.env.GROK_BOT_LOCAL_ONLY === "1") throw new ${requiredError[1]}();\n`;
  const tokenInsertion = tokenBodyIndex + " {\n".length;
  text = text.slice(0, tokenInsertion) + guard + text.slice(tokenInsertion);

  const loginAnchor = "      async login() {\n";
  const loginIndex = text.indexOf(loginAnchor, tokenInsertion);
  if (loginIndex < 0 || loginIndex - tokenInsertion > 10000)
    throw new Error(`Patch anchor not found: ${label} vendor login isolation`);
  const loginInsertion = loginIndex + loginAnchor.length;
  return text.slice(0, loginInsertion) + guard + text.slice(loginInsertion);
}

function patchWindowsAppUserModelIdSource(text) {
  const readyAnchor = '.whenReady()\n  .then(async () => {';
  const readyIndex = text.lastIndexOf(readyAnchor);
  if (readyIndex < 0)
    throw new Error("Patch anchor not found: Windows application id");
  const readyLineStart = text.lastIndexOf("\n", readyIndex) + 1;
  const receiverLineEnd = readyLineStart - 1;
  const receiverLineStart = text.lastIndexOf("\n", receiverLineEnd - 1) + 1;
  const appExpression = text
    .slice(receiverLineStart, receiverLineEnd)
    .replace(/\r$/, "")
    .trim();
  if (!/^[A-Za-z_$][\w$]*(?:\.[A-Za-z_$][\w$]*)*$/.test(appExpression))
    throw new Error("Patch anchor not found: Windows application id receiver");
  const appId = `if (process.platform === "win32") {\n  ${appExpression}.setAppUserModelId("io.github.limonlimez.openbot");\n}\n`;
  return text.slice(0, receiverLineStart) + appId + text.slice(receiverLineStart);
}

function patchAccountRuntimeIsolationSource(text) {
  const claimAnchor = ".abandonForeignOnboardingMirror()";
  const claimIndex = text.indexOf(claimAnchor);
  if (claimIndex < 0 || text.indexOf(claimAnchor, claimIndex + 1) >= 0)
    throw new Error("Patch anchor not found or not unique: verified local gateway mode");
  const authorizerIndex = text.lastIndexOf("\nfunction ", claimIndex);
  if (authorizerIndex < 0 || claimIndex - authorizerIndex > 3000)
    throw new Error("Patch anchor not found: account authorizer");
  const predicate = `\nfunction isCodexLocalGatewayMode() {
  return isCodexBotWrappedLaunchEnvironment();
}`;
  text = text.slice(0, authorizerIndex) + predicate + text.slice(authorizerIndex);

  const serviceAnchor = "SandCursorAuthService:";
  const freshnessIndex = text.indexOf("currentAuthStatusFreshness:");
  const serviceIndex = text.lastIndexOf(serviceAnchor, freshnessIndex);
  if (serviceIndex < 0 || freshnessIndex < 0 || freshnessIndex - serviceIndex > 20000)
    throw new Error("Patch anchor not found: local coordinator account observation region");
  const observationRegion = text.slice(serviceIndex, freshnessIndex);
  const observation = observationRegion.match(
    /([A-Za-z_$][\w$]*)\.observe\(([A-Za-z_$][\w$]*)\);/,
  );
  if (!observation)
    throw new Error("Patch anchor not found: local coordinator account observation");
  const observationText = observation[0];
  const syntheticObservation = `${observation[1]}.observe(isCodexLocalGatewayMode() ? { kind: "logged-in", authId: "codex-bot-local" } : ${observation[2]});`;
  const emissionRegionStart = Math.max(0, serviceIndex - 10000);
  const emissionRegion = text.slice(emissionRegionStart, serviceIndex);
  const emissions = [
    ...emissionRegion.matchAll(
      /([A-Za-z_$][\w$]*)\.emitAuthStatus\(\{ \.\.\.([A-Za-z_$][\w$]*), freshness: ([A-Za-z_$][\w$]*) \}\)/g,
    ),
  ];
  if (emissions.length !== 1)
    throw new Error("Patch anchor not found or not unique: local auth status emission");
  const [, authOwner, , freshnessCounter] = emissions[0];
  const emptyRuntimePattern = new RegExp(
    `if \\(${observation[1]} == null\\) \\{\\s+([A-Za-z_$][\\w$]*)\\(([A-Za-z_$][\\w$]*), ${observation[2]}\\);\\s+return;\\s+\\}`,
  );
  const emptyRuntime = emptyRuntimePattern.exec(observationRegion);
  if (!emptyRuntime)
    throw new Error("Patch anchor not found: local auth status without account runtime");
  const emptyRuntimeText = emptyRuntime[0];
  const syntheticStatus = `{ kind: "logged-in", authId: "codex-bot-local", name: "Open Bot", displayName: "Open Bot", email: null, isAnysphereUser: false }`;
  const localEmptyRuntime = `if (${observation[1]} == null) {
          if (isCodexLocalGatewayMode()) {
            ${authOwner}.emitAuthStatus({ ...${syntheticStatus}, freshness: ++${freshnessCounter} });
            return;
          }
          ${emptyRuntime[1]}(${emptyRuntime[2]}, ${observation[2]});
          return;
        }`;
  const emptyRuntimeIndex = serviceIndex + observationRegion.indexOf(emptyRuntimeText);
  text =
    text.slice(0, emptyRuntimeIndex) +
    localEmptyRuntime +
    text.slice(emptyRuntimeIndex + emptyRuntimeText.length);

  const shiftedServiceIndex = serviceIndex + localEmptyRuntime.length - emptyRuntimeText.length;
  const shiftedFreshnessIndex = freshnessIndex + localEmptyRuntime.length - emptyRuntimeText.length;
  const shiftedObservationRegion = text.slice(shiftedServiceIndex, shiftedFreshnessIndex);
  const shiftedObservationIndex =
    shiftedServiceIndex + shiftedObservationRegion.indexOf(observationText);
  text =
    text.slice(0, shiftedObservationIndex) +
    syntheticObservation +
    text.slice(shiftedObservationIndex + observationText.length);

  const coordinatorAnchor = "[sand][coordinator-account]";
  const coordinatorIndex = text.indexOf(coordinatorAnchor);
  const servicesIndex = text.indexOf('markPhase("services")', coordinatorIndex);
  if (coordinatorIndex < 0 || servicesIndex < 0 || servicesIndex - coordinatorIndex > 5000)
    throw new Error("Patch anchor not found: local coordinator startup region");
  const startupRegion = text.slice(coordinatorIndex, servicesIndex);
  const startup = startupRegion.match(
    /await ([A-Za-z_$][\w$]*)\.start\(await ([A-Za-z_$][\w$]*)\.getStatus\(\)\)/,
  );
  if (!startup)
    throw new Error("Patch anchor not found: local coordinator startup account");
  const startupText = startup[0];
  const syntheticStartup = `await ${startup[1]}.start(isCodexLocalGatewayMode() ? { kind: "logged-in", authId: "codex-bot-local" } : await ${startup[2]}.getStatus())`;
  const startupIndex = coordinatorIndex + startupRegion.indexOf(startupText);
  return (
    text.slice(0, startupIndex) +
    syntheticStartup +
    text.slice(startupIndex + startupText.length)
  );
}

function patchDesktopLocalEdgesSource(text) {
  const descriptorAnchor = 'process.env.SAND_HOST_GATEWAY_URL?.trim()';
  const descriptorIndex = text.lastIndexOf(descriptorAnchor);
  const descriptorEnd = text.indexOf("hasExistingDurableData:", descriptorIndex);
  if (descriptorIndex < 0 || descriptorEnd < 0 || descriptorEnd - descriptorIndex > 3000)
    throw new Error(
      `Patch anchor not found: local descriptor binding bypass region (${descriptorIndex}, ${descriptorEnd})`,
    );
  let descriptorRegion = text.slice(descriptorIndex, descriptorEnd);
  const bindingAssignment = descriptorRegion.match(
    /([A-Za-z_$][\w$]*)\s*=\s*\n?\s*([A-Za-z_$][\w$]*)\s*==\s*null\s*\|\|\s*\2\.length\s*===\s*0\s*\n?\s*\?\s*null\s*\n?\s*:\s*/,
  );
  if (!bindingAssignment)
    throw new Error("Patch anchor not found: local descriptor binding bypass");
  const guardedBinding = bindingAssignment[0].replace(
    `${bindingAssignment[2]} == null`,
    `isCodexLocalGatewayMode() || ${bindingAssignment[2]} == null`,
  );
  descriptorRegion = descriptorRegion.replace(bindingAssignment[0], guardedBinding);
  text =
    text.slice(0, descriptorIndex) +
    descriptorRegion +
    text.slice(descriptorEnd);

  const edgeAnchor = "getSandAccessFresh: async";
  const edgeIndex = text.indexOf(edgeAnchor);
  if (edgeIndex < 0 || text.indexOf(edgeAnchor, edgeIndex + 1) >= 0)
    throw new Error("Patch anchor not found or not unique: desktop synthetic local identity");
  const edgeFunctionIndex = text.lastIndexOf("\nfunction ", edgeIndex);
  const edgeBodyIndex = text.indexOf(" {\n", edgeFunctionIndex);
  if (edgeFunctionIndex < 0 || edgeBodyIndex < 0 || edgeIndex - edgeFunctionIndex > 5000)
    throw new Error("Patch anchor not found: desktop account edge function");
  const identityHelpers = `\nfunction codexLocalAuthIdentity() {
  return {
    kind: "logged-in",
    authId: "codex-bot-local",
    name: "Open Bot",
    displayName: "Open Bot",
    email: null,
    isAnysphereUser: false
  };
}`;
  text = text.slice(0, edgeFunctionIndex) + identityHelpers + text.slice(edgeFunctionIndex);
  const shiftedEdgeBodyIndex = edgeBodyIndex + identityHelpers.length;
  const localPort = `  if (process.env.GROK_BOT_LOCAL_ONLY === "1") {
    const identity = () => codexLocalAuthIdentity();
    const access = async () => ({ state: "granted", reason: "none" });
    return {
      getSandAccess: access,
      getSandAccessFresh: access,
      getAuthStatus: async () => identity(),
      login: async () => identity(),
      addAccount: async () => identity(),
      switchAccount: async () => identity(),
      listAccounts: async () => ({ accounts: [], activeAccountId: "codex-bot-local", corrupt: false }),
      cancelLogin: async () => identity(),
      logout: async () => identity(),
      updateAccountName: async (name) => ({ ...identity(), displayName: name }),
      getAvatar: async () => null,
      getMachines: async () => null,
      updateMachineLabel: async () => null,
      getWeeklyUsage: async () => null,
      getUsageSummary: async () => null,
      getPrReviewPreferences: async () => ({ user: undefined, team: undefined }),
      getPrivacyModeEnabled: async () => true,
      cancelTrial: async () => ({ ok: false, message: "Vendor account services are disabled in Open Bot local-only mode." }),
      invokeDashboardAction: async () => ({ ok: false, message: "Vendor account services are disabled in Open Bot local-only mode." })
    };
  }\n`;
  const insertionIndex = shiftedEdgeBodyIndex + " {\n".length;
  text = text.slice(0, insertionIndex) + localPort + text.slice(insertionIndex);

  const authWiringAnchor = "reportSessionSettlement:";
  const authWiringIndex = text.lastIndexOf(authWiringAnchor);
  const authWiringStart = text.lastIndexOf("openExternal: async", authWiringIndex);
  if (authWiringStart < 0 || authWiringIndex - authWiringStart > 1500)
    throw new Error("Patch anchor not found: ultimate auth browser launch guard");
  const authOpenIndex = text.indexOf(".shell.openExternal(", authWiringStart);
  const authLineStart = text.lastIndexOf("\n", authOpenIndex) + 1;
  if (authOpenIndex < 0 || authOpenIndex > authWiringIndex)
    throw new Error("Patch anchor not found: auth browser launch");
  text =
    text.slice(0, authLineStart) +
    '      if (process.env.GROK_BOT_LOCAL_ONLY === "1") return;\n' +
    text.slice(authLineStart);

  const attachmentProtocol = '.protocol !== "file:" ? null :';
  const protocolIndex = text.lastIndexOf(attachmentProtocol);
  if (protocolIndex < 0)
    throw new Error("Patch anchor not found: Windows file attachment normalization");
  const returnIndex = text.lastIndexOf("    return ", protocolIndex);
  const returnEnd = text.indexOf(";\n", protocolIndex);
  if (returnIndex < 0 || returnEnd < 0 || protocolIndex - returnIndex > 200)
    throw new Error("Patch anchor not found: Windows attachment return");
  const originalExpression = text.slice(returnIndex + "    return ".length, returnEnd);
  const normalizedReturn = `    const filePath = ${originalExpression};\n    if (filePath == null) return null;\n    return process.platform === "win32" && /^\\/[A-Za-z]:\\//.test(filePath) ? filePath.slice(1) : filePath`;
  text = text.slice(0, returnIndex) + normalizedReturn + text.slice(returnEnd);

  return patchWindowsAppUserModelIdSource(text);
}

function patchDbHandleRegistrySource(text) {
  const classAnchor = "resolvedDbPath;";
  const classIndex = text.indexOf(classAnchor);
  if (classIndex < 0 || text.indexOf(classAnchor, classIndex + 1) >= 0)
    throw new Error("Patch anchor not found or not unique: SandAgentDb handle registry");
  const constructorIndex = text.indexOf("    constructor(", classIndex);
  const seedIndex = text.indexOf("    seedDefaultMetadataIfMissing()", constructorIndex);
  const tryIndex = text.lastIndexOf("      try {\n", seedIndex);
  if (
    constructorIndex < 0 ||
    seedIndex < 0 ||
    tryIndex < constructorIndex ||
    seedIndex - constructorIndex > 5000
  )
    throw new Error("Patch anchor not found: track every live SandAgentDb instance by its resolved path");
  const register = `      const dbHandleRegistry = globalThis.__openBotSandDbHandles ??= new Map();
      const dbHandles = dbHandleRegistry.get(this.resolvedDbPath) ?? new Set();
      dbHandles.add(this);
      dbHandleRegistry.set(this.resolvedDbPath, dbHandles);
`;
  text = text.slice(0, tryIndex) + register + text.slice(tryIndex);

  const closeAnchor = "    close(";
  const closeIndex = text.indexOf(closeAnchor, seedIndex + register.length);
  const closeBodyIndex = text.indexOf(" {\n", closeIndex);
  if (closeIndex < 0 || closeBodyIndex < 0 || closeBodyIndex - closeIndex > 200)
    throw new Error("Patch anchor not found: untrack closed SandAgentDb instances");
  const unregister = `      const dbHandleRegistry = globalThis.__openBotSandDbHandles;
      const dbHandles = dbHandleRegistry?.get(this.resolvedDbPath);
      dbHandles?.delete(this);
      if (dbHandles?.size === 0) dbHandleRegistry.delete(this.resolvedDbPath);
`;
  const closeInsertion = closeBodyIndex + " {\n".length;
  return text.slice(0, closeInsertion) + unregister + text.slice(closeInsertion);
}

function patchGroupTaskOrchestrationSource(text) {
  const depsAnchor = "groupOrchestratorDeps(";
  const depsIndex = text.lastIndexOf(depsAnchor);
  const depsHeadEnd = text.indexOf(" {\n", depsIndex);
  const depsParam = text
    .slice(depsIndex + depsAnchor.length, depsHeadEnd)
    .split(",")[0]
    .trim();
  const sharedIndex = text.indexOf("isSharedRoom:", depsHeadEnd);
  const resolveIndex = text.indexOf("resolveMembers:", sharedIndex);
  if (!depsParam || sharedIndex < 0 || resolveIndex < 0 || resolveIndex - sharedIndex > 500)
    throw new Error("Patch anchor not found: group task tracker host bridge");
  const sharedLineEnd = text.indexOf("\n", sharedIndex) + 1;
  const trackerDeps = `      groupId: ${depsParam}.id,
      taskTracker: process.env.GROK_BOT_WINDOWS_COMPUTER_BRIDGE
        ? require(process.env.GROK_BOT_WINDOWS_COMPUTER_BRIDGE).groupTaskTracker
        : null,
`;
  text = text.slice(0, sharedLineEnd) + trackerDeps + text.slice(sharedLineEnd);

  const classAnchor = "var Ivt = class {";
  const classIndex = text.indexOf(classAnchor);
  const runStart = text.indexOf("  async run(", classIndex);
  const runOneTurn = text.indexOf("  async runOneTurn(", runStart);
  if (classIndex < 0 || runStart < 0 || runOneTurn < 0 || runOneTurn - runStart > 10000)
    throw new Error("Patch anchor not found: parallel group opening dispatch");
  const runArg = text.slice(runStart, text.indexOf(") {", runStart)).match(/run\(([^)]*)/)?.[1]?.trim();
  if (!runArg)
    throw new Error("Patch anchor not found: group run argument");
  const runReplacement = `  async run(${runArg}) {
    const members = await this.deps.resolveMembers(${runArg}.memberIds);
    if (members.length === 0) return;
    const memberById = new Map(members.map((member) => [member.id, member]));
    let totalMessages = 0;
    const historyForTask = this.deps.readHistory();
    const latestTaskEntry = [...historyForTask].reverse().find((entry) => entry?.role === "user");
    const task = this.deps.taskTracker?.begin({
      groupId: this.deps.groupId,
      groupName: ${runArg}.group.name,
      summary: typeof latestTaskEntry?.content === "string" ? latestTaskEntry.content : "Working on the latest group request",
      members,
    });
    try {
      for (let round = 0; round < iVn; round++) {
        if (!this.deps.isCurrent()) return;
        const responderIds = m6i(members, this.deps.readHistory()).map((member) => member.id);
        const speakerIds = d6i(responderIds, round).slice(0, Math.max(0, hcn - totalMessages));
        let messagesThisRound = 0;
        const runMember = async (memberId) => {
          if (!this.deps.isCurrent()) return { member: null, sent: [] };
          const member = memberById.get(memberId);
          if (member == null) return { member: null, sent: [] };
          this.deps.taskTracker?.updateMember(this.deps.groupId, task?.id, member.id, "working");
          try {
            const isWindingDown = round === iVn - 1 || hcn - totalMessages <= c6i;
            const sent = await this.runOneTurn(${runArg}.group, member, members, isWindingDown);
            this.deps.taskTracker?.updateMember(this.deps.groupId, task?.id, member.id, sent.length > 0 ? "complete" : "passed");
            return { member, sent };
          } catch (error) {
            this.deps.taskTracker?.updateMember(this.deps.groupId, task?.id, member.id, "blocked");
            return { member, sent: [] };
          }
        };
        const turns = round === 0
          ? await Promise.all(speakerIds.map(runMember))
          : await (async () => {
              const ordered = [];
              for (const memberId of speakerIds) ordered.push(await runMember(memberId));
              return ordered;
            })();
        for (const { member, sent } of turns) {
          if (member == null) continue;
          let hitCap = false;
          for (const content of sent) {
            this.deps.postMemberMessage(member, content);
            totalMessages++;
            messagesThisRound++;
            if (totalMessages >= hcn) {
              hitCap = true;
              break;
            }
          }
          this.deps.finalizeMemberTurn?.(member);
          if (hitCap) return;
        }
        if (members.length === 1 || messagesThisRound === 0) return;
      }
    } finally {
      this.deps.taskTracker?.complete(this.deps.groupId, task?.id);
    }
  }
`;
  return text.slice(0, runStart) + runReplacement + text.slice(runOneTurn);
}

function patchReliableDeletionSource(text) {
  const deleteStart = text.indexOf("  async deleteAgents(");
  const runStart = text.indexOf("  async runDeleteAgents(", deleteStart);
  const runEnd = text.indexOf("  async interruptAgentForDeletion(", runStart);
  if (deleteStart < 0 || runStart < 0 || runEnd < 0)
    throw new Error("Patch anchor not found: reliable agent deletion methods");

  let deleteRegion = text.slice(deleteStart, runStart);
  const deleteArgs = deleteRegion.match(/async deleteAgents\(([^)]*)\)/)?.[1]?.trim();
  const idsVariable = deleteRegion.match(/let ([A-Za-z_$][\w$]*) = new Set\(/)?.[1];
  const catchVariable = deleteRegion.match(/catch \(([A-Za-z_$][\w$]*)\)/)?.[1];
  if (!deleteArgs || !idsVariable || !catchVariable)
    throw new Error("Patch anchor not found: delete failure diagnostics");
  const catchAnchor = `    } catch (${catchVariable}) {\n`;
  deleteRegion = deleteRegion.replace(
    catchAnchor,
    `${catchAnchor}      console.error("[sand] deleteAgents failed for " + [...${idsVariable}].join(",") + ": " + (${catchVariable}?.stack || ${catchVariable}?.message || String(${catchVariable})));\n`,
  );
  text = text.slice(0, deleteStart) + deleteRegion + text.slice(runStart);

  const shiftedRunStart = text.indexOf("  async runDeleteAgents(", deleteStart);
  const shiftedRunEnd = text.indexOf("  async interruptAgentForDeletion(", shiftedRunStart);
  let runRegion = text.slice(shiftedRunStart, shiftedRunEnd);
  const runArg = runRegion.match(/async runDeleteAgents\(([^)]*)\)/)?.[1]?.trim();
  const activeMatch = runRegion.match(
    /let ([A-Za-z_$][\w$]*) = await this\.tm\.sessions\.tryEnsureSession\(\),\n\s*([A-Za-z_$][\w$]*) = \1 != null && ([A-Za-z_$][\w$]*)\.has\(\1\.id\),\n\s*([A-Za-z_$][\w$]*) = ([A-Za-z_$][\w$]*)\(\);/,
  );
  if (!runArg || !activeMatch || activeMatch[3] !== runArg)
    throw new Error("Patch anchor not found: active delete session state");
  const [, active, deletingActive, , stats, createStats] = activeMatch;
  const helpers = `
    const closeAgentBlobWorker = async (agentId) => {
      const workerPool = this.tm.sessionStore.materialization?.workerPool;
      if (workerPool == null) return;
      await workerPool.closeStore(require("node:path").join(this.tm.sessionStore.getAgentDir(agentId), "conversation-blobs.db"));
    };
    const closeAllAgentBlobWorkers = async () => {
      await this.tm.sessionStore.closeWorkerPool();
    };
    const closeTrackedAgentDbs = (agentId) => {
      const dbPath = require("node:path").resolve(this.tm.sessionStore.getAgentDir(agentId), "store.db");
      const dbHandles = globalThis.__openBotSandDbHandles?.get(dbPath);
      for (const db of [...(dbHandles ?? [])]) db.close({ checkpoint: true });
    };
    const quarantineLockedSession = async (agentId) => {
      const fs = require("node:fs/promises");
      const path = require("node:path");
      const sourceDir = this.tm.sessionStore.getAgentDir(agentId);
      await fs.writeFile(path.join(sourceDir, ".open-bot-deleted"), JSON.stringify({ agentId, deletedAt: new Date().toISOString() }), "utf8");
      this.tm.sessionStore.extrasCache?.delete(agentId);
      const reap = async (attempt = 0) => {
        try {
          await fs.rm(sourceDir, { recursive: true, force: true });
        } catch {
          if (attempt >= 60) return;
          const timer = setTimeout(() => void reap(attempt + 1), 1000);
          timer.unref?.();
        }
      };
      void reap();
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
          const transientLock = ["EBUSY", "EPERM", "ENOTEMPTY"].includes(error?.code) || /\\b(?:EBUSY|EPERM|ENOTEMPTY)\\b/.test(String(error?.message || ""));
          if (!transientLock) throw error;
          if (attempt === attempts - 1) {
            await quarantineLockedSession(agentId);
            return;
          }
          await new Promise((resolve) => setTimeout(resolve, 75));
        }
      }
      throw lastError;
    };`;
  runRegion = runRegion.replace(
    activeMatch[0],
    `let ${active} = this.tm.sessions.activeSession,\n      ${deletingActive} = ${active} != null && ${runArg}.has(${active}.id),\n      ${stats} = ${createStats}();${helpers}`,
  );

  const nonActiveAnchor = `      if (p === ${active}?.id) continue;\n`;
  if (!runRegion.includes(nonActiveAnchor))
    throw new Error("Patch anchor not found: non-active deletion loop");
  runRegion = runRegion.replace(
    nonActiveAnchor,
    `${nonActiveAnchor}      const openSession = this.tm.sessions.liveSessions.get(p);\n      if (openSession != null) {\n        await openSession.agentStore.dispose();\n        openSession.db.close({ checkpoint: true });\n      }\n      await closeAgentBlobWorker(p);\n      closeTrackedAgentDbs(p);\n`,
  );
  runRegion = runRegion.replace(
    "await this.tm.sessionStore.deleteSession(p)",
    "await deleteSessionAfterWorkersStop(p)",
  );

  const activeTeardown = `    ((${stats}.successorMs += Date.now() - a),
      await ${active}.agentStore.dispose(),
      this.tm.runnerRegistry.runners.delete(${active}.id),
      this.tm.sessions.liveSessions.delete(${active}.id),
      this.tm.sessions.pendingSessionOpens.delete(${active}.id),
      this.tm.runLifecycle.closeSessionWhenIdle(${active}));`;
  if (!runRegion.includes(activeTeardown))
    throw new Error("Patch anchor not found: active agent teardown");
  runRegion = runRegion.replace(
    activeTeardown,
    `    ${stats}.successorMs += Date.now() - a;
    this.tm.unwatchActiveSession();
    await ${active}.agentStore.dispose();
    ${active}.db.close({ checkpoint: true });
    if (this.tm.sessions.activeSession === ${active}) this.tm.sessions.activeSession = null;
    await this.tm.runLifecycle.retireSession(${active});
    this.tm.runnerRegistry.runners.delete(${active}.id);
    this.tm.sessions.liveSessions.delete(${active}.id);
    this.tm.sessions.pendingSessionOpens.delete(${active}.id);
    this.tm.runLifecycle.closeSessionWhenIdle(${active});
    await closeAllAgentBlobWorkers();
    closeTrackedAgentDbs(${active}.id);`,
  );
  runRegion = runRegion.replace(
    `await this.tm.sessionStore.deleteSession(${active}.id)`,
    `await deleteSessionAfterWorkersStop(${active}.id)`,
  );
  text = text.slice(0, shiftedRunStart) + runRegion + text.slice(shiftedRunEnd);

  const markerFilter = (source, methodAnchor) => {
    const methodIndex = source.indexOf(methodAnchor);
    const filterIndex = source.indexOf("return e.filter((n) => n.isDirectory()).map((n) => n.name);", methodIndex);
    if (methodIndex < 0 || filterIndex < 0 || filterIndex - methodIndex > 1000)
      throw new Error(`Patch anchor not found: tombstone filter ${methodAnchor}`);
    const replacement = `return e.filter((n) => n.isDirectory() && !require("node:fs").existsSync(require("node:path").join(this.host?.rootDir ?? this.rootDir, n.name, ".open-bot-deleted"))).map((n) => n.name);`;
    return source.slice(0, filterIndex) + replacement + source.slice(filterIndex + "return e.filter((n) => n.isDirectory()).map((n) => n.name);".length);
  };
  text = markerFilter(text, "    async listAgentRecordIds() {");
  text = markerFilter(text, "  async listAgentIds() {");
  text = text.replace(
    "  agentExists(e) {\n    return (0, mS.existsSync)(hc(this.rootDir, e));\n  }",
    '  agentExists(e) {\n    return (0, mS.existsSync)(hc(this.rootDir, e)) && !require("node:fs").existsSync(require("node:path").join(this.getAgentDir(e), ".open-bot-deleted"));\n  }',
  );
  text = text.replace(
    "  agentDirExists(e) {\n    return (0, mS.existsSync)(this.getAgentDir(e));\n  }",
    '  agentDirExists(e) {\n    return (0, mS.existsSync)(this.getAgentDir(e)) && !require("node:fs").existsSync(require("node:path").join(this.getAgentDir(e), ".open-bot-deleted"));\n  }',
  );
  return text;
}

function patchHostInferenceIsolationSource(text) {
  const noTrainingAnchor = ".NO_TRAINING:";
  const noTrainingIndex = text.indexOf(noTrainingAnchor);
  if (noTrainingIndex < 0)
    throw new Error("Patch anchor not found: host privacy lookup isolation");
  const privacyStart = text.lastIndexOf("\nasync function ", noTrainingIndex);
  const privacyBody = text.indexOf(" {\n", privacyStart);
  const privacyEnum = text
    .slice(privacyStart, noTrainingIndex + noTrainingAnchor.length)
    .match(/case ([A-Za-z_$][\w$]*)\.NO_TRAINING:/)?.[1];
  if (privacyStart < 0 || privacyBody < 0 || !privacyEnum)
    throw new Error("Patch anchor not found: host privacy function");
  const privacyInsert = privacyBody + " {\n".length;
  text =
    text.slice(0, privacyInsert) +
    `  if (process.env.GROK_BOT_LOCAL_ONLY === "1") return ${privacyEnum}.NO_TRAINING;\n` +
    text.slice(privacyInsert);

  const labelingAnchor = ".recordAgentFollowupClassification(";
  const labelingIndex = text.indexOf(labelingAnchor);
  const labelingStart = text.lastIndexOf("\nfunction ", labelingIndex);
  const labelingBody = text.indexOf(" {\n", labelingStart);
  if (labelingIndex < 0 || labelingStart < 0 || labelingBody < 0)
    throw new Error("Patch anchor not found: host labeling client isolation");
  const labelingInsert = labelingBody + " {\n".length;
  const labelingGuard = `  if (process.env.GROK_BOT_LOCAL_ONLY === "1") {
    return {
      recordFollowupClassification: async () => {},
      recordPostTurnLabeling: async () => {}
    };
  }
`;
  text = text.slice(0, labelingInsert) + labelingGuard + text.slice(labelingInsert);

  const skipAnchor = "return s?.skipLabeling === !0 ||";
  text = replaceOnce(
    text,
    skipAnchor,
    'return process.env.GROK_BOT_LOCAL_ONLY === "1" || s?.skipLabeling === !0 ||',
    "host followup labeling isolation",
  );
  const postTurnAnchor = "    recordPostTurnLabeling(o) {\n";
  text = replaceOnce(
    text,
    postTurnAnchor,
    `${postTurnAnchor}      if (process.env.GROK_BOT_LOCAL_ONLY === "1") return;\n`,
    "host post-turn labeling isolation",
  );
  const readinessAnchor =
    "      isReady: async () =>\n        process.env.SAND_AGENT_MOCK_RESPONSE != null ||";
  text = replaceOnce(
    text,
    readinessAnchor,
    '      isReady: async () =>\n        process.env.GROK_BOT_LOCAL_ONLY === "1" ||\n        process.env.SAND_AGENT_MOCK_RESPONSE != null ||',
    "local inference readiness",
  );
  return text;
}

function patchHostExtensionIsolationSource(text) {
  const insertExtensionGuard = (source, id, guard, label) => {
    const idIndex = source.indexOf(`id: "${id}"`);
    const startIndex = source.indexOf("start: (", idIndex);
    const bodyIndex = source.indexOf(" => {\n", startIndex);
    if (idIndex < 0 || startIndex < 0 || bodyIndex < 0 || bodyIndex - idIndex > 1000)
      throw new Error(`Patch anchor not found: ${label}`);
    const insertion = bodyIndex + " => {\n".length;
    return source.slice(0, insertion) + guard + source.slice(insertion);
  };
  text = insertExtensionGuard(
    text,
    "codebase-telemetry",
    '    if (process.env.GROK_BOT_LOCAL_ONLY === "1") return { flushPendingUploads: async () => {} };\n',
    "codebase telemetry isolation",
  );
  text = insertExtensionGuard(
    text,
    "managed-setup",
    `    if (process.env.GROK_BOT_LOCAL_ONLY === "1") {
      return {
        dispose: () => {},
        skillsCatalog: async () => [],
        ensureManagedSkill: async () => false,
        resolveTeamRules: async () => []
      };
    }
`,
    "managed vendor setup isolation",
  );
  return patchInferenceIsolationSource(text, "host");
}

function patchHostComputerScreenshotMimeSource(text) {
  if (SUPPORTED.version !== "0.24.0") return text;

  const bridgeMime =
    'process.env.GROK_BOT_WINDOWS_COMPUTER_BRIDGE ? "image/png" : "image/webp"';

  text = replaceOnce(
    text,
    'snapshotDataUrl: `data:image/webp;base64,${s}`',
    'snapshotDataUrl: `data:${process.env.GROK_BOT_WINDOWS_COMPUTER_BRIDGE ? "image/png" : "image/webp"};base64,${s}`',
    "0.24 handoff screenshot MIME",
  );
  text = replaceOnce(
    text,
    'AQ(t.result.value.screenshot, "image/webp", n)',
    `AQ(t.result.value.screenshot, ${bridgeMime}, n)`,
    "0.24 computer image result MIME",
  );
  text = replaceOnce(
    text,
    'Buffer.from(s.result.value.screenshot, "base64"),\n      "image/webp",',
    `Buffer.from(s.result.value.screenshot, "base64"),\n      ${bridgeMime},`,
    "0.24 persisted computer image MIME",
  );
  text = replaceOnce(
    text,
    "  return (\n    n.screenshotPath != null &&",
    "  return (\n    n.log != null && n.log.length > 0 && r.push(n.log),\n    n.screenshotPath != null &&",
    "0.24 computer page text evidence",
  );

  return text;
}

function patchHostLocalRoutineSchedulerSource(text) {
  if (SUPPORTED.version !== "0.24.0") return text;

  const region = 'id: "automations",';
  const scheduler = `    let localRoutineWakesSuspended = false;
    let localRoutineScanInFlight = false;
    const localRoutineRunsInFlight = new Set();
    const localRoutineRecentlyCompleted = new Map();
    const localRoutineIntervalMs = 15e3;
    const localRoutineCatchupWindowMs = 24 * 60 * 60 * 1e3;
    const localRoutineCompletionGuardMs = 5 * 60 * 1e3;
    const latestDueRoutineTime = (automation, nowMs, timeZone) => {
      const originalAnchor = Number(automation.lastRunAt ?? automation.createdAt);
      const anchor = Number.isFinite(originalAnchor)
        ? Math.max(originalAnchor, nowMs - localRoutineCatchupWindowMs)
        : nowMs - localRoutineCatchupWindowMs;
      let latest = null;
      for (const schedule of t6e(automation.trigger)) {
        let cursor = anchor;
        for (let step = 0; step < 2048; step += 1) {
          const nextRunAt = nUi(schedule, cursor, timeZone);
          if (nextRunAt == null || nextRunAt > nowMs || nextRunAt <= cursor) break;
          latest = latest == null || nextRunAt > latest ? nextRunAt : latest;
          cursor = nextRunAt;
        }
      }
      return latest;
    };
    const localRoutineTick = async () => {
      if (process.env.GROK_BOT_LOCAL_ROUTINES !== "1" || localRoutineWakesSuspended || localRoutineScanInFlight) return;
      localRoutineScanInFlight = true;
      try {
        const nowMs = Date.now();
        for (const [runUuid, completedAt] of localRoutineRecentlyCompleted) {
          if (nowMs - completedAt > localRoutineCompletionGuardMs) localRoutineRecentlyCompleted.delete(runUuid);
        }
        const timeZone = t.deps.settings.getUserTimeZone();
        const entries = await e.listAllAutomationDefinitions();
        for (const { agentId, automation } of entries) {
          if (!automation.isEnabled) continue;
          const scheduledForMs = latestDueRoutineTime(automation, nowMs, timeZone);
          if (scheduledForMs == null) continue;
          const runUuid = \`local-\${agentId}-\${automation.id}-\${scheduledForMs}\`;
          if (localRoutineRunsInFlight.has(runUuid) || localRoutineRecentlyCompleted.has(runUuid)) continue;
          localRoutineRunsInFlight.add(runUuid);
          void e.runServerScheduledAutomation({ agentId, automation, runUuid, scheduledForMs }).then(() => {
            localRoutineRecentlyCompleted.set(runUuid, Date.now());
            console.info(\`[open-bot:automation] local scheduled run completed for \${agentId}/\${automation.id}\`);
          }).catch((error4) => {
            console.error(\`[open-bot:automation] local scheduled fire failed for \${agentId}/\${automation.id}: \${error4 instanceof Error ? error4.message : String(error4)}\`);
          }).finally(() => {
            localRoutineRunsInFlight.delete(runUuid);
          });
        }
      } finally {
        localRoutineScanInFlight = false;
      }
    };
    const requestLocalRoutineTick = () => void localRoutineTick().catch((error4) => {
      console.error(\`[open-bot:automation] local scheduler tick failed: \${error4 instanceof Error ? error4.message : String(error4)}\`);
    });
    const localRoutineTimer = process.env.GROK_BOT_LOCAL_ROUTINES === "1"
      ? setInterval(requestLocalRoutineTick, localRoutineIntervalMs)
      : null;
    if (localRoutineTimer != null) requestLocalRoutineTick();
`;

  text = replaceInRegion(
    text,
    region,
    "    f.start();\n",
    `    f.start();\n${scheduler}`,
    "0.24 local routine scheduler",
  );
  text = replaceInRegion(
    text,
    region,
    "      t.onStop(async () => {\n        (w(), g(), A(), h.dispose(), d.stop(), await f.stop());",
    "      t.onStop(async () => {\n        if (localRoutineTimer != null) clearInterval(localRoutineTimer);\n        (w(), g(), A(), h.dispose(), d.stop(), await f.stop());",
    "0.24 routine timer shutdown",
  );
  text = replaceInRegion(
    text,
    region,
    "        suspendWakes: async () => {\n          (h.suspend(), d.stop(), await f.stop());",
    "        suspendWakes: async () => {\n          localRoutineWakesSuspended = true;\n          (h.suspend(), d.stop(), await f.stop());",
    "0.24 routine suspend",
  );
  text = replaceInRegion(
    text,
    region,
    "        resumeWakes: () => {\n          (h.resume(), f.start(), d.start());",
    "        resumeWakes: () => {\n          localRoutineWakesSuspended = false;\n          (h.resume(), f.start(), d.start());\n          requestLocalRoutineTick();",
    "0.24 routine resume",
  );

  return text;
}

function patchHostBrowserSeatLifecycleSource(text) {
  if (SUPPORTED.version !== "0.24.0") return text;

  const region = "function xto(t)";
  const provision = `      try {
        const seatBridgePath = process.env.GROK_BOT_WINDOWS_COMPUTER_BRIDGE;
        if (process.env.GROK_BOT_USE_LOCAL_COMPUTER === "1" && seatBridgePath) {
          await require(seatBridgePath).manager.ensureSeat(f.agent.id);
        }
      } catch (error) {
        console.error("[open-bot:browser-seat] Unable to provision the new bot's browser seat", error);
      }
`;
  text = replaceInRegion(
    text,
    region,
    '      t.extensions.api("telemetry").analytics.markActive("user_action");',
    `${provision}      t.extensions.api("telemetry").analytics.markActive("user_action");`,
    "0.24 automatic browser seat",
  );

  const cleanup = `        try {
          const seatBridgePath = process.env.GROK_BOT_WINDOWS_COMPUTER_BRIDGE;
          if (seatBridgePath) await require(seatBridgePath).manager.closeSeatForKey(w);
        } catch (error) {
          console.error("[open-bot:browser-seat] Unable to close a deleted bot's browser seat", error);
        }
`;
  text = replaceInRegion(
    text,
    region,
    "        (await t.releaseAgentBox(w),",
    `${cleanup}        (await t.releaseAgentBox(w),`,
    "0.24 browser seat cleanup",
  );

  return text;
}

function patchHostConnectedAppsToolsSource(text) {
  if (SUPPORTED.version !== "0.24.0") return text;

  const definitions = `var openBotConnectedAppsSearchParameters = y.object({
  query: y.string().trim().min(1).max(500).describe("What you need to find or do in the user's connected apps."),
  apps: y.array(y.string().trim().min(1).max(80)).max(8).optional().describe("Optional connected app slugs to narrow the search.")
});
var openBotConnectedAppsExecuteParameters = y.object({
  tool_slug: y.string().regex(/^[A-Z0-9][A-Z0-9_]{0,159}$/),
  arguments: y.record(y.string(), y.unknown()),
  direct_user_request: y.boolean().default(false).describe("Set true only when the user's current message directly requests this external write. Read actions do not need it. Destructive actions remain blocked.")
});
function openBotConnectedAppsManager() {
  const bridgePath = process.env.GROK_BOT_WINDOWS_COMPUTER_BRIDGE?.trim();
  return bridgePath ? require(bridgePath).composioManager : null;
}
function createOpenBotConnectedAppsSearchTool(manager) {
  return bi({ manager }, {
    id: "PLATFORM_ACTION",
    name: "SearchConnectedApps",
    description: "Search only the apps connected in Open Bot and return a small set of relevant Composio actions with their required inputs. Use this before RunConnectedAppAction. Never claim an app is connected unless this tool returns it.",
    parameters: openBotConnectedAppsSearchParameters,
    describeActivity: () => ({ target: "Searching connected apps" }),
    execute: async (_ctx, args, deps) => JSON.stringify(await deps.manager.search(args.query, args.apps))
  });
}
function openBotConnectedAppActivity(toolSlug) {
  const app = String(toolSlug || "").split("_").filter(Boolean).slice(0, 2).map((part) => part.charAt(0) + part.slice(1).toLowerCase()).join(" ");
  return app ? "Using " + app : "Using connected app";
}
function createOpenBotConnectedAppsExecuteTool(manager) {
  return bi({ manager }, {
    id: "PLATFORM_ACTION",
    name: "RunConnectedAppAction",
    description: "Run one exact action returned by SearchConnectedApps. Read actions run normally. For an external write, direct_user_request may be true only when the user's current message directly asks for that exact outcome. Open Bot always blocks destructive delete/remove/revoke/cancel/archive actions.",
    parameters: openBotConnectedAppsExecuteParameters,
    describeActivity: (args) => ({ target: openBotConnectedAppActivity(args.tool_slug) }),
    execute: async (_ctx, args, deps) => JSON.stringify(await deps.manager.execute(args.tool_slug, args.arguments, { userAuthorizedWrite: args.direct_user_request === true }))
  });
}
`;
  const toolSessionAnchor = "    toolSession: r,";
  const toolSessionIndex = text.indexOf(toolSessionAnchor);
  const functionStart = text.lastIndexOf("\nfunction ", toolSessionIndex);
  const functionBody = text.indexOf(" {\n", functionStart);
  if (
    toolSessionIndex < 0 ||
    text.indexOf(toolSessionAnchor, toolSessionIndex + toolSessionAnchor.length) >= 0 ||
    functionStart < 0 ||
    functionBody < 0 ||
    toolSessionIndex - functionStart > 1200
  )
    throw new Error("Patch anchor not found or not unique: 0.24 turn tool builder");
  const functionHeader = text.slice(functionStart + 1, functionBody + 3);
  text = text.slice(0, functionStart + 1) + definitions + text.slice(functionStart + 1);

  const relocatedStart = text.indexOf(functionHeader, functionStart + definitions.length);
  const toolArrayIndex = text.indexOf("\n    F = [],", relocatedStart);
  const declarationEnd = text.indexOf(";\n  if (", toolArrayIndex);
  if (
    relocatedStart < 0 ||
    toolArrayIndex < 0 ||
    declarationEnd < 0 ||
    declarationEnd - relocatedStart > 3000
  )
    throw new Error("Patch anchor not found: 0.24 connected apps tool registration");
  const registration = `;\n  const openBotComposio = openBotConnectedAppsManager();
  if (!t.isSubagentRunner && openBotComposio?.status().configured === true) {
    F.push(createOpenBotConnectedAppsSearchTool(openBotComposio), createOpenBotConnectedAppsExecuteTool(openBotComposio));
  }`;
  text =
    text.slice(0, declarationEnd) +
    registration +
    text.slice(declarationEnd + 1);
  return text;
}

function patchHostComputerExecutorSource(text) {
  if (SUPPORTED.version !== "0.24.0") return text;

  text = replaceOnce(
    text,
    "  let s = await e.get(ac).execute(t, r);",
    `  const bridgePath = process.env.GROK_BOT_WINDOWS_COMPUTER_BRIDGE?.trim();
  const useLocalComputer = process.env.GROK_BOT_USE_LOCAL_COMPUTER === "1";
  const seatKey = typeof n.seatKey === "string" ? n.seatKey.trim() : "";
  if (useLocalComputer && (!bridgePath || !seatKey)) {
    throw new Error("A stable employee browser-seat key is required in local computer mode.");
  }
  const computerUse = useLocalComputer
    ? require(bridgePath).createExecutor({ ComputerUseResult: Xd, ComputerUseSuccess: GI, ComputerUseError: Zd, Coordinate: ns, seatKey })
    : e.get(ac);
  let s = await computerUse.execute(t, r);`,
    "0.24 browser-seat executor",
  );
  text = replaceOnce(
    text,
    "          getPersistImage: () => t.persistImage,\n          isUnicodeTypingEnabled:",
    "          getPersistImage: () => t.persistImage,\n          seatKey: t.resolveBoxId(),\n          isUnicodeTypingEnabled:",
    "0.24 stable employee Computer seat key",
  );
  text = replaceOnce(
    text,
    "F.push(mio(p, { getPersistImage: () => t.persistImage })),",
    "F.push(mio(p, { getPersistImage: () => t.persistImage, seatKey: t.resolveBoxId() })),",
    "0.24 stable employee Screenshot seat key",
  );
  return text;
}

function patchHostDirectLocalComputerSource(text) {
  if (SUPPORTED.version !== "0.24.0") return text;

  text = replaceOnce(
    text,
    "    t.isComputerUseSubagent &&\n      t.remoteBoxHasDesktop &&",
    '    (t.isComputerUseSubagent || (!t.isSubagentRunner && !t.isSharedRoomRunner && process.env.GROK_BOT_USE_LOCAL_COMPUTER === "1")) &&\n      t.remoteBoxHasDesktop &&',
    "0.24 direct local Computer availability",
  );
  text = replaceOnce(
    text,
    "    if (t.isSubagentRunner) return null;\n    let b = t.isBrowserUseSubagentEnabled?.() === !0;",
    `    if (t.isSubagentRunner) return null;
    if (process.env.GROK_BOT_USE_LOCAL_COMPUTER === "1" && t.remoteBoxHasDesktop && t.getRemoteBoxAvailable()) {
      return [
        "## Your computer",
        "You have Computer and the read-only Screenshot on your own employee browser seat. Use Computer directly for browser and desktop work, including public web research; do not substitute Shell curl, Python networking, or a background computerUse task when Computer is listed.",
        "Computer follows the app's real per-action computer policy. If an action needs approval, the app presents the real Computer approval card. Do not invent an approval, ask only in prose, or tell the user to change Shell or another unrelated permission.",
        "A denied Shell call does not mean browser access is blocked. Continue through Computer, inspect the returned screenshot after each material action, and verify the destination or result before reporting success.",
        "Stop for passwords, 2FA, captchas, payments, or other sensitive human-only steps and hand control to the user."
      ].join("\\n");
    }
    let b = t.isBrowserUseSubagentEnabled?.() === !0;`,
    "0.24 direct local Computer guidance",
  );
  text = replaceOnce(
    text,
    '    let G = e.api("forever-box").box,',
    '    let G = process.env.GROK_BOT_USE_LOCAL_COMPUTER === "1" ? w.box : e.api("forever-box").box,',
    "0.24 local employee computer",
  );
  text = replaceOnce(
    text,
    "        isBrowserUseSubagentEnabled: () => b.isBrowserUseSubagentEnabled(),",
    '        isBrowserUseSubagentEnabled: () => process.env.GROK_BOT_USE_LOCAL_COMPUTER === "1" ? false : b.isBrowserUseSubagentEnabled(),',
    "0.24 browser subagent isolation",
  );
  return text;
}

function patchElectronMain(root) {
  const file = path.join(root, "dist", "electron-main", "main.cjs");
  formatRenderer(file);
  let text = fs.readFileSync(file, "utf8");
  const strictDirective = text.includes('(\"use strict\");')
    ? '(\"use strict\");'
    : '"use strict";';
  const strictIndex = text.indexOf(strictDirective);
  if (strictIndex < 0)
    throw new Error("Electron local-only startup anchor not found");
  const localOnlyBootstrap = `"use strict";
function showCodexBotLocalOnlyLaunchError(detail) {
  const message = "Open Bot must start through its local runtime. " + detail;
  process.stderr.write("[codex-bot] " + message + "\\n");
  try {
    require("electron").dialog.showErrorBox("Open Bot could not start", message);
  } catch {}
}
function isCodexBotWrappedLaunchEnvironment() {
  const stateRoot = process.env.CODEX_BOT_STATE_ROOT?.trim();
  const descriptor = process.env.SAND_HOST_GATEWAY_URL?.trim();
  if (!stateRoot || !require("node:path").win32.isAbsolute(stateRoot) || !descriptor) return false;
  const prefix = "http://127.0.0.1:";
  if (!descriptor.startsWith(prefix)) return false;
  const portText = descriptor.slice(prefix.length);
  if (!/^[1-9][0-9]{0,4}$/.test(portText)) return false;
  const port = Number(portText);
  if (!Number.isInteger(port) || port > 65535) return false;
  try {
    const url = new URL(descriptor);
    return url.protocol === "http:"
      && url.hostname === "127.0.0.1"
      && url.username === ""
      && url.password === ""
      && url.pathname === "/"
      && url.search === ""
      && url.hash === ""
      && url.port === String(port);
  } catch {
    return false;
  }
}
function handOffDirectCodexBotLaunch() {
  if (process.platform !== "win32") return;
  if (isCodexBotWrappedLaunchEnvironment()) return;
  const path = require("node:path");
  const fs = require("node:fs");
  const systemRoot = process.env.SystemRoot?.trim();
  const installRoot = path.resolve(process.resourcesPath, "..", "..");
  const launcher = path.join(installRoot, "tools", "runtime", "Launch-Codex-Bot.ps1");
  const powershell = systemRoot && path.isAbsolute(systemRoot)
    ? path.join(systemRoot, "System32", "WindowsPowerShell", "v1.0", "powershell.exe")
    : "";
  if (!powershell || !fs.existsSync(powershell) || !fs.existsSync(launcher)) {
    showCodexBotLocalOnlyLaunchError("The installed local launcher or Windows PowerShell is missing. Please repair the installation.");
    process.exit(1);
  }
  try {
    const launcherResult = require("node:child_process").spawnSync(
      powershell,
      ["-NoLogo", "-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass", "-File", launcher],
      { cwd: installRoot, stdio: "ignore", windowsHide: true }
    );
    if (launcherResult.error) throw launcherResult.error;
    if (launcherResult.signal) throw new Error("local launcher was terminated by signal " + launcherResult.signal);
    if (!Number.isInteger(launcherResult.status)) throw new Error("local launcher did not report an exit code");
    if (launcherResult.status !== 0) throw new Error("local launcher exited with code " + launcherResult.status);
    process.exit(0);
  } catch (error) {
    showCodexBotLocalOnlyLaunchError("The local launcher failed: " + (error?.message || String(error)));
    process.exit(1);
  }
}
handOffDirectCodexBotLaunch();
process.env.GROK_BOT_LOCAL_ONLY = "1";
process.env.SAND_DISABLE_TELEMETRY = "1";
process.env.SAND_DISABLE_ANALYTICS = "1";
process.env.SAND_DISABLE_UPDATES = "1";
process.env.SAND_BACKEND_URL = "http://127.0.0.1:1";
`;
  text =
    text.slice(0, strictIndex) +
    localOnlyBootstrap +
    text.slice(strictIndex + strictDirective.length);
  text = patchExperimentIsolationSource(text, "desktop");
  text = patchInferenceIsolationSource(text, "desktop");
  text = patchVendorAuthIsolationSource(text, "desktop");
  text = patchAccountRuntimeIsolationSource(text);
  text = patchDesktopLocalEdgesSource(text);
  fs.writeFileSync(file, text, "utf8");
}

function patchLocalExec(root) {
  const file = path.join(root, "dist", "local-exec-daemon", "main.cjs");
  formatRenderer(file);
  verifyLocalExecComputerIsolationSource(fs.readFileSync(file, "utf8"));
}

function patchHost(root) {
  const file = path.join(root, "dist", "host", "host-main.cjs");
  formatRenderer(file);
  let text = fs.readFileSync(file, "utf8");
  const strictDirective = text.includes('(\"use strict\");')
    ? '(\"use strict\");'
    : '"use strict";';
  const strictIndex = text.indexOf(strictDirective);
  if (strictIndex < 0) throw new Error("Host startup bridge anchor not found");
  const startupBridge = `"use strict";
process.env.GROK_BOT_LOCAL_ONLY = "1";
process.env.SAND_DISABLE_TELEMETRY = "1";
process.env.SAND_DISABLE_ANALYTICS = "1";
process.env.SAND_DISABLE_UPDATES = "1";
process.env.SAND_BACKEND_URL = "http://127.0.0.1:1";
try {
  const seatBridgePath = process.env.GROK_BOT_WINDOWS_COMPUTER_BRIDGE;
  if (process.env.GROK_BOT_USE_LOCAL_COMPUTER === "1" && seatBridgePath) require(seatBridgePath).startViewServer?.();
} catch (error) {
  console.error("[codex-bot] failed to start the live browser-seat bridge", error);
}
`;
  text =
    text.slice(0, strictIndex) +
    startupBridge +
    text.slice(strictIndex + strictDirective.length);

  const inferenceAnchor = ".requestedModel, void 0,";
  const inferenceAnchorIndex = text.indexOf(inferenceAnchor);
  const inferenceStart = text.lastIndexOf("\nfunction ", inferenceAnchorIndex);
  const inferenceEnd = text.indexOf("\nvar ", inferenceAnchorIndex);
  if (inferenceStart < 0 || inferenceEnd < 0)
    throw new Error("Inference function patch anchors not found");
  const inferenceFunctionHead = text.slice(inferenceStart + 1, text.indexOf(" {", inferenceStart));
  const inferenceArgs = inferenceFunctionHead.match(/\(([^)]*)\)$/)?.[1]?.trim();
  const inferenceRegion = text.slice(inferenceStart, inferenceEnd);
  const middleware = inferenceRegion.match(/\.getSession\(([A-Za-z_$][\w$]*)\)/)?.[1];
  if (!inferenceArgs || !middleware)
    throw new Error("Inference function semantic anchors not found");
  const inferenceReplacement = `\n${inferenceFunctionHead} {
  const bridgePath = process.env.GROK_BOT_CLIPROXY_BRIDGE;
  if (bridgePath == null || bridgePath.trim() === "") {
    throw new Error("GROK_BOT_CLIPROXY_BRIDGE is required in the Open Bot build.");
  }
  return require(bridgePath).createPromptSession(${inferenceArgs}, ${middleware});
}`;
  text =
    text.slice(0, inferenceStart) +
    inferenceReplacement +
    text.slice(inferenceEnd);
  text = patchHostAgentIdentitySource(text);
  text = patchDbHandleRegistrySource(text);

  text = patchGroupTaskOrchestrationSource(text);

  text = patchReliableDeletionSource(text);
  if (SUPPORTED.version === "0.18.0") {
  text = replaceOnce(
    text,
    "      this.tm.runnerRegistry.runners.delete(id);\n      this.tm.sessions.liveSessions.delete(id);",
    `      const openSession = this.tm.sessions.liveSessions.get(id);
      if (openSession != null) {
        await openSession.agentStore.dispose();
        openSession.db.close({ checkpoint: true });
      }
      await closeAgentBlobWorker(id);
      closeTrackedAgentDbs(id);
      this.tm.runnerRegistry.runners.delete(id);
      this.tm.sessions.liveSessions.delete(id);`,
    "close non-active agent worker before deleting its database",
  );
  text = replaceOnce(
    text,
    `    } catch (error4) {
      for (const id of ids) {
        if (this.tm.sessionStore.agentDirExists(id)) this.tm.sessions.deletedAgentIds.delete(id);
      }
      throw error4;
    }
  }
  async runDeleteAgents(ids) {`,
    `    } catch (error4) {
      console.error(
        "[sand] deleteAgents failed for " + [...ids].join(",") + ": " + errorLogTag(error4),
      );
      for (const id of ids) {
        if (this.tm.sessionStore.agentDirExists(id)) this.tm.sessions.deletedAgentIds.delete(id);
      }
      throw error4;
    }
  }
  async runDeleteAgents(ids) {`,
    "log the real local deletion failure before returning it to the client",
  );
  text = replaceOnce(
    text,
    "    await active.agentStore.dispose();\n    this.tm.runnerRegistry.runners.delete(active.id);",
    "    this.tm.unwatchActiveSession();\n    await active.agentStore.dispose();\n    active.db.close({ checkpoint: true });\n    if (this.tm.sessions.activeSession === active) {\n      this.tm.sessions.activeSession = null;\n    }\n    await this.tm.runLifecycle.retireSession(active);\n    this.tm.runnerRegistry.runners.delete(active.id);",
    "retire the active agent before deleting its database",
  );
  text = replaceOnce(
    text,
    "    this.tm.runLifecycle.closeSessionWhenIdle(active);\n    await this.tm.sessionStore.deleteSession(active.id);",
    "    this.tm.runLifecycle.closeSessionWhenIdle(active);\n    // retireSession disposes the store a second time and can lazily recreate its\n    // transcript worker. Shut the pool down only after every retirement hook has\n    // run, immediately before Windows removes the agent directory.\n    await closeAllAgentBlobWorkers();\n    closeTrackedAgentDbs(active.id);\n    await this.tm.sessionStore.deleteSession(active.id);",
    "close the final active-agent worker after retirement",
  );
  text = replaceOnce(
    text,
    "  async runDeleteAgents(ids) {\n    const active = await this.tm.sessions.tryEnsureSession();",
    `  async runDeleteAgents(ids) {
    const closeAgentBlobWorker = async (agentId) => {
      // The per-agent worker can retain store.db as a legacy migration source
      // after the session database closes. Terminate only this agent's worker
      // before Windows removes the session directory.
      const workerPool = this.tm.sessionStore.materialization?.workerPool;
      if (workerPool == null) return;
      await workerPool.closeStore(
        require("node:path").join(this.tm.sessionStore.getAgentDir(agentId), "conversation-blobs.db"),
      );
    };
    const closeAllAgentBlobWorkers = async () => {
      // The active session can have more than one materialized transcript
      // connection. Use the store's full, supported worker-pool shutdown after
      // its checkpointed database close so Windows can remove its directory.
      await this.tm.sessionStore.closeWorkerPool();
    };
    const closeTrackedAgentDbs = (agentId) => {
      const dbPath = require("node:path").resolve(
        this.tm.sessionStore.getAgentDir(agentId),
        "store.db",
      );
      const dbHandles = globalThis.__openBotSandDbHandles?.get(dbPath);
      for (const db of [...(dbHandles ?? [])]) {
        db.close({ checkpoint: true });
      }
    };
    const quarantineLockedSession = async (agentId) => {
      // Windows can keep a closed SQLite mapping attributed to System (PID 4),
      // and Windows also refuses to rename a directory containing that mapping.
      // Persist a tiny deletion marker in place instead. Every roster/open path
      // treats a marked folder as absent, while a background reap removes the
      // physical files as soon as the kernel releases them.
      const fs = require("node:fs/promises");
      const path = require("node:path");
      const sourceDir = this.tm.sessionStore.getAgentDir(agentId);
      await fs.writeFile(
        path.join(sourceDir, ".open-bot-deleted"),
        JSON.stringify({ agentId, deletedAt: new Date().toISOString() }),
        "utf8",
      );
      this.tm.sessionStore.extrasCache?.delete(agentId);
      publishTranscriptMutation({ kind: "agent-removed", agentId });
      const reap = async (attempt = 0) => {
        try {
          await fs.rm(sourceDir, { recursive: true, force: true });
        } catch {
          if (attempt >= 60) return;
          const timer = setTimeout(() => void reap(attempt + 1), 1000);
          timer.unref?.();
        }
      };
      void reap();
    };
    const deleteSessionAfterWorkersStop = async (agentId) => {
      // Electron/SQLite can retain a file handle for several seconds after the
      // renderer and its transcript worker have been disposed. Windows refuses
      // a directory unlink while that handle is draining, so give the teardown
      // a bounded retry window instead of surfacing a false delete failure.
      // Logical deletion should feel immediate. One short retry catches a
      // handle that is already draining; persistent Windows mappings are then
      // tombstoned in place and reaped asynchronously instead of holding the
      // renderer's Delete button for several seconds.
      const attempts = process.platform === "win32" ? 2 : 1;
      let lastError;
      for (let attempt = 0; attempt < attempts; attempt += 1) {
        try {
          // A profile/config watcher or late transcript callback can recreate a
          // handle after the initial teardown. Re-close only this agent's worker
          // and every tracked DB handle immediately before every unlink attempt.
          await closeAgentBlobWorker(agentId);
          closeTrackedAgentDbs(agentId);
          await this.tm.sessionStore.deleteSession(agentId);
          return;
        } catch (error) {
          lastError = error;
          // Electron can surface an fs error after it has been serialized by a
          // worker boundary, which preserves the Windows error name only in
          // the message. Treat that form exactly like the native error code.
          const transientLock = ["EBUSY", "EPERM", "ENOTEMPTY"].includes(error?.code) ||
            /\\b(?:EBUSY|EPERM|ENOTEMPTY)\\b/.test(String(error?.message || ""));
          if (!transientLock) throw error;
          if (attempt === attempts - 1) {
            await quarantineLockedSession(agentId);
            return;
          }
          if (attempt === 0) {
            console.warn("[sand] retrying locked agent deletion for " + agentId);
          }
          await new Promise((resolve) => setTimeout(resolve, Math.min(75 * (attempt + 1), 1000)));
        }
      }
      throw lastError;
    };
    // Deletion must never open the target merely to remove it. On Windows that
    // races the isolation worker startup against teardown and can leave the RPC
    // pending forever while the UI says \"Deleting...\". The renderer can only
    // delete the currently selected session here, so use the already-open
    // session reference; a null reference safely follows the inactive path.
    const active = this.tm.sessions.activeSession;`,
    "retry transient transcript-worker locks before deleting an agent session",
  );
  text = replaceAllExactInRegion(
    text,
    "// src/host/extensions/session/session-materialization.ts",
    "// src/host/extensions/session/session-mutations.ts",
    "    return entries.filter((entry) => entry.isDirectory()).map((entry) => entry.name);",
    `    const deletedMarker = ".open-bot-deleted";
    const liveEntries = entries.filter(
      (entry) => entry.isDirectory() && !require("node:fs").existsSync(
        require("node:path").join(this.host.rootDir, entry.name, deletedMarker),
      ),
    );
    // A tombstone normally disappears during the live background reap. If the
    // process exited first, the next startup reaps it after Windows released all
    // handles. Cleanup is best-effort and never makes the deleted bot visible.
    for (const entry of entries) {
      if (!entry.isDirectory() || liveEntries.includes(entry)) continue;
      void require("node:fs/promises").rm(
        require("node:path").join(this.host.rootDir, entry.name),
        { recursive: true, force: true },
      ).catch(() => {});
    }
    return liveEntries.map((entry) => entry.name);`,
    1,
    "hide and reap persistently tombstoned agent records",
  );
  text = replaceAllExactInRegion(
    text,
    "// src/host/extensions/session/session-roster.ts",
    "// src/host/extensions/session/agent-session.ts",
    "    entries.filter((entry) => entry.isDirectory()).map(async (entry) => {",
    `    entries.filter(
      (entry) => entry.isDirectory() && !require("node:fs").existsSync(
        require("node:path").join(host.rootDir, entry.name, ".open-bot-deleted"),
      ),
    ).map(async (entry) => {`,
    1,
    "hide persistently tombstoned agents from the roster",
  );
  text = replaceOnce(
    text,
    "    return (0, import_node_fs77.existsSync)(getAgentDbPath(this.rootDir, agentId));",
    `    return (0, import_node_fs77.existsSync)(getAgentDbPath(this.rootDir, agentId)) &&
      !require("node:fs").existsSync(
        require("node:path").join(this.getAgentDir(agentId), ".open-bot-deleted"),
      );`,
    "treat persistently tombstoned agents as gone",
  );
  text = replaceOnce(
    text,
    "    return (0, import_node_fs77.existsSync)(this.getAgentDir(agentId));",
    `    return (0, import_node_fs77.existsSync)(this.getAgentDir(agentId)) &&
      !require("node:fs").existsSync(
        require("node:path").join(this.getAgentDir(agentId), ".open-bot-deleted"),
      );`,
    "do not roll back deletion after a persistent tombstone",
  );
  text = replaceAllExactInRegion(
    text,
    "  async runDeleteAgents(ids) {",
    "  // Stops a to-be-deleted agent's in-flight work before its data is removed.",
    "await this.tm.sessionStore.deleteSession(id);",
    "await deleteSessionAfterWorkersStop(id);",
    1,
    "non-active agent delete retry",
  );
  text = replaceAllExactInRegion(
    text,
    "  async runDeleteAgents(ids) {",
    "  // Stops a to-be-deleted agent's in-flight work before its data is removed.",
    "await this.tm.sessionStore.deleteSession(active.id);",
    "await deleteSessionAfterWorkersStop(active.id);",
    1,
    "active agent delete retry",
  );
  }

  text = patchExperimentIsolationSource(text, "host");
  text = patchHostInferenceIsolationSource(text);
  text = patchHostExtensionIsolationSource(text);
  text = patchHostComputerScreenshotMimeSource(text);

  if (SUPPORTED.version === "0.18.0") {
  text = replaceAllExact(
    text,
    "mimeType: DEFAULT_SCREENSHOT_MIME_TYPE",
    'mimeType: process.env.GROK_BOT_WINDOWS_COMPUTER_BRIDGE ? "image/png" : DEFAULT_SCREENSHOT_MIME_TYPE',
    2,
    "computer screenshot MIME",
  );
  text = replaceOnce(
    text,
    "snapshotDataUrl: `data:image/webp;base64,${screenshot}`",
    'snapshotDataUrl: `data:${process.env.GROK_BOT_WINDOWS_COMPUTER_BRIDGE ? "image/png" : "image/webp"};base64,${screenshot}`',
    "handoff screenshot MIME",
  );
  }

  text = patchHostLocalRoutineSchedulerSource(text);
  if (SUPPORTED.version === "0.18.0") {
  const automationRegion = "var automationsExtension = defineHostExtension";
  const scheduler = `    let localRoutineWakesSuspended = false;
    let localRoutineScanInFlight = false;
    const localRoutineRunsInFlight = new Set();
    const localRoutineRecentlyCompleted = new Map();
    const localRoutineIntervalMs = 15e3;
    const localRoutineCatchupWindowMs = 24 * 60 * 60 * 1e3;
    const localRoutineCompletionGuardMs = 5 * 60 * 1e3;
    const latestDueRoutineTime = (automation, nowMs, timeZone) => {
      const originalAnchor = Number(automation.lastRunAt ?? automation.createdAt);
      const anchor = Number.isFinite(originalAnchor) ? Math.max(originalAnchor, nowMs - localRoutineCatchupWindowMs) : nowMs - localRoutineCatchupWindowMs;
      let latest = null;
      for (const schedule of triggerCronSchedules(automation.trigger)) {
        let cursor = anchor;
        for (let step = 0; step < 2048; step += 1) {
          const nextRunAt = computeNextRunAt(schedule, cursor, timeZone);
          if (nextRunAt == null || nextRunAt > nowMs || nextRunAt <= cursor) break;
          latest = latest == null || nextRunAt > latest ? nextRunAt : latest;
          cursor = nextRunAt;
        }
      }
      return latest;
    };
    const localRoutineTick = async () => {
      if (process.env.GROK_BOT_LOCAL_ROUTINES !== "1" || localRoutineWakesSuspended || localRoutineScanInFlight) return;
      localRoutineScanInFlight = true;
      try {
        const nowMs = Date.now();
        for (const [runUuid, completedAt] of localRoutineRecentlyCompleted) {
          if (nowMs - completedAt > localRoutineCompletionGuardMs) localRoutineRecentlyCompleted.delete(runUuid);
        }
        const timeZone = context2.deps.settings.getUserTimeZone();
        const entries = await transcript.listAllAutomationDefinitions();
        for (const { agentId, automation } of entries) {
          if (!automation.isEnabled) continue;
          const scheduledForMs = latestDueRoutineTime(automation, nowMs, timeZone);
          if (scheduledForMs == null) continue;
          const runUuid = \`local-\${agentId}-\${automation.id}-\${scheduledForMs}\`;
          if (localRoutineRunsInFlight.has(runUuid) || localRoutineRecentlyCompleted.has(runUuid)) continue;
          localRoutineRunsInFlight.add(runUuid);
          void transcript.runServerScheduledAutomation({ agentId, automation, runUuid, scheduledForMs }).then(() => {
            localRoutineRecentlyCompleted.set(runUuid, Date.now());
            console.info(\`[codex-bot:automation] local scheduled run completed for \${agentId}/\${automation.id}\`);
          }).catch((error4) => {
            console.error(\`[codex-bot:automation] local scheduled fire failed for \${agentId}/\${automation.id}: \${errorMessage(error4)}\`);
          }).finally(() => {
            localRoutineRunsInFlight.delete(runUuid);
          });
        }
      } finally {
        localRoutineScanInFlight = false;
      }
    };
    const requestLocalRoutineTick = () => void localRoutineTick().catch((error4) => {
      console.error(\`[codex-bot:automation] local scheduler tick failed: \${errorMessage(error4)}\`);
    });
    const localRoutineTimer = process.env.GROK_BOT_LOCAL_ROUTINES === "1" ? setInterval(requestLocalRoutineTick, localRoutineIntervalMs) : null;
    if (localRoutineTimer != null) requestLocalRoutineTick();
`;
  text = replaceInRegion(
    text,
    automationRegion,
    "    hub.start();\n",
    `    hub.start();\n${scheduler}`,
    "local routine scheduler",
  );
  text = replaceInRegion(
    text,
    automationRegion,
    "    context2.onStop(async () => {",
    "    context2.onStop(async () => {\n      if (localRoutineTimer != null) clearInterval(localRoutineTimer);",
    "routine timer shutdown",
  );
  text = replaceInRegion(
    text,
    automationRegion,
    "      suspendWakes: async () => {\n        watcher.suspend();",
    "      suspendWakes: async () => {\n        localRoutineWakesSuspended = true;\n        watcher.suspend();",
    "routine suspend",
  );
  text = replaceInRegion(
    text,
    automationRegion,
    "      resumeWakes: () => {\n        watcher.resume();",
    "      resumeWakes: () => {\n        localRoutineWakesSuspended = false;\n        watcher.resume();",
    "routine resume",
  );
  text = replaceInRegion(
    text,
    automationRegion,
    "        fireConsumer.start();\n      },",
    "        fireConsumer.start();\n        requestLocalRoutineTick();\n      },",
    "routine resume tick",
  );
  }

  text = patchHostBrowserSeatLifecycleSource(text);
  if (SUPPORTED.version === "0.18.0") {
  const seatProvision = `    try {
      const seatBridgePath = process.env.GROK_BOT_WINDOWS_COMPUTER_BRIDGE;
      if (process.env.GROK_BOT_USE_LOCAL_COMPUTER === "1" && seatBridgePath) {
        await require(seatBridgePath).manager.ensureSeat(result.agent.id);
      }
    } catch (error) {
      console.error("[codex-browser-seat] Unable to provision the new bot's browser seat", error);
    }
`;
  text = replaceAllExactInRegion(
    text,
    "  const mintAgent = async (args) => {",
    "\n  };\n  return {",
    "    return result;",
    `${seatProvision}    return result;`,
    1,
    "automatic browser seat",
  );
  const seatClose = `      try {
        const seatBridgePath = process.env.GROK_BOT_WINDOWS_COMPUTER_BRIDGE;
        if (seatBridgePath) await require(seatBridgePath).manager.closeSeatForKey(args.id);
      } catch (error) {
        console.error("[codex-browser-seat] Unable to close the deleted bot's browser seat", error);
      }
`;
  text = replaceAllExactInRegion(
    text,
    "    deleteAgent: async (args) => {",
    "\n    deleteAgents: async (args) => {",
    "      deps.hostEvents.emit({",
    `${seatClose}      deps.hostEvents.emit({`,
    1,
    "browser seat cleanup",
  );
  const batchSeatClose = `        try {
          const seatBridgePath = process.env.GROK_BOT_WINDOWS_COMPUTER_BRIDGE;
          if (seatBridgePath) await require(seatBridgePath).manager.closeSeatForKey(id);
        } catch (error) {
          console.error("[codex-browser-seat] Unable to close a batch-deleted bot's browser seat", error);
        }
`;
  text = replaceAllExactInRegion(
    text,
    "    deleteAgents: async (args) => {",
    "\n    duplicateAgent: (args) =>",
    "        deps.hostEvents.emit({",
    `${batchSeatClose}        deps.hostEvents.emit({`,
    1,
    "batch browser seat cleanup",
  );
  }
  if (SUPPORTED.version === "0.24.0") {
    text = replaceOnce(
      text,
      "    skillsCatalog: () => o.skillsCatalog(),",
      '    skillsCatalog: () => process.env.GROK_BOT_LOCAL_ROUTINES === "1" ? Promise.resolve([]) : o.skillsCatalog(),',
      "0.24 remote plugin catalog",
    );
  } else {
    text = replaceOnce(
      text,
      "    skillsCatalog: () => managedSetup.skillsCatalog(),",
      '    skillsCatalog: () => process.env.GROK_BOT_LOCAL_ROUTINES === "1" ? Promise.resolve([]) : managedSetup.skillsCatalog(),',
      "remote plugin catalog",
    );
  }

  text = patchHostConnectedAppsToolsSource(text);
  if (SUPPORTED.version === "0.18.0") {
  text = replaceOnce(
    text,
    "function buildTurnTools(host, turn, props) {",
    `var openBotConnectedAppsSearchParameters = external_exports.object({
  query: external_exports.string().trim().min(1).max(500).describe("What you need to find or do in the user's connected apps."),
  apps: external_exports.array(external_exports.string().trim().min(1).max(80)).max(8).optional().describe("Optional connected app slugs to narrow the search.")
});
var openBotConnectedAppsExecuteParameters = external_exports.object({
  tool_slug: external_exports.string().regex(/^[A-Z0-9][A-Z0-9_]{0,159}$/),
  arguments: external_exports.record(external_exports.string(), external_exports.unknown()),
  direct_user_request: external_exports.boolean().default(false).describe("Set true only when the user's current message directly requests this external write. Read actions do not need it. Destructive actions remain blocked.")
});
function openBotConnectedAppsManager() {
  const bridgePath = process.env.GROK_BOT_WINDOWS_COMPUTER_BRIDGE?.trim();
  return bridgePath ? require(bridgePath).composioManager : null;
}
function createOpenBotConnectedAppsSearchTool(manager) {
  return defineCommunicateTool({ manager }, {
    id: "PLATFORM_ACTION",
    name: "SearchConnectedApps",
    description: "Search only the apps connected in Open Bot and return a small set of relevant Composio actions with their required inputs. Use this before RunConnectedAppAction. Never claim an app is connected unless this tool returns it.",
    parameters: openBotConnectedAppsSearchParameters,
    describeActivity: () => ({ target: "Searching connected apps" }),
    execute: async (_ctx, args, deps) => JSON.stringify(await deps.manager.search(args.query, args.apps))
  });
}
function openBotConnectedAppActivity(toolSlug) {
  const app = String(toolSlug || "").split("_").filter(Boolean).slice(0, 2).map((part) => part.charAt(0) + part.slice(1).toLowerCase()).join(" ");
  return app ? "Using " + app : "Using connected app";
}
function createOpenBotConnectedAppsExecuteTool(manager) {
  return defineCommunicateTool({ manager }, {
    id: "PLATFORM_ACTION",
    name: "RunConnectedAppAction",
    description: "Run one exact action returned by SearchConnectedApps. Read actions run normally. For an external write, direct_user_request may be true only when the user's current message directly asks for that exact outcome. Open Bot always blocks destructive delete/remove/revoke/cancel/archive actions.",
    parameters: openBotConnectedAppsExecuteParameters,
    describeActivity: (args) => ({ target: openBotConnectedAppActivity(args.tool_slug) }),
    execute: async (_ctx, args, deps) => JSON.stringify(await deps.manager.execute(args.tool_slug, args.arguments, { userAuthorizedWrite: args.direct_user_request === true }))
  });
}
function buildTurnTools(host, turn, props) {`,
    "connected apps tool definitions",
  );
  text = replaceOnce(
    text,
    "  const tools = [];\n  const shellFileOutputThresholdBytes =",
    `  const tools = [];
  const openBotComposio = openBotConnectedAppsManager();
  if (!host.isSubagentRunner && openBotComposio?.status().configured === true) {
    tools.push(createOpenBotConnectedAppsSearchTool(openBotComposio), createOpenBotConnectedAppsExecuteTool(openBotComposio));
  }
  const shellFileOutputThresholdBytes =`,
    "connected apps tool registration",
  );
  }

  if (SUPPORTED.version === "0.18.0") {
  text = replaceOnce(
    text,
    "  if (success2.screenshotPath != null && success2.screenshotPath.length > 0) {",
    `  if (success2.log != null && success2.log.length > 0) {
    lines2.push(success2.log);
  }
  if (success2.screenshotPath != null && success2.screenshotPath.length > 0) {`,
    "computer page text evidence",
  );
  text = replaceOnce(
    text,
    '    return createImageResult(output.result.value.screenshot, "image/webp", summary);',
    '    return createImageResult(output.result.value.screenshot, process.env.GROK_BOT_WINDOWS_COMPUTER_BRIDGE ? "image/png" : "image/webp", summary);',
    "computer image result",
  );
  }
  text = patchHostComputerExecutorSource(text);
  if (SUPPORTED.version === "0.18.0") {
  text = replaceOnce(
    text,
    "  const computerUse = resourceAccessor.get(computerUseExecutorResource);",
    `  const bridgePath = process.env.GROK_BOT_WINDOWS_COMPUTER_BRIDGE?.trim();
  const useLocalComputer = process.env.GROK_BOT_USE_LOCAL_COMPUTER === "1";
  const seatKey = typeof deps.seatKey === "string" ? deps.seatKey.trim() : "";
  if (useLocalComputer && (!bridgePath || !seatKey)) {
    throw new Error("A stable employee browser-seat key is required in local computer mode.");
  }
  const computerUse = useLocalComputer
    ? require(bridgePath).createExecutor({ ComputerUseResult, ComputerUseSuccess, ComputerUseError, Coordinate, seatKey })
    : resourceAccessor.get(computerUseExecutorResource);`,
    "browser-seat executor",
  );
  if (SUPPORTED.version === "0.18.0") {
  text = replaceInRegion(
    text,
    "async function executeAndPersistComputerUse",
    '      "image/webp"',
    '      process.env.GROK_BOT_WINDOWS_COMPUTER_BRIDGE ? "image/png" : "image/webp"',
    "persisted computer image MIME",
  );
  }
  text = replaceAllExactInRegion(
    text,
    "      createComputerTool(remoteBoxResourceAccessor, {",
    "\n  if (host.isBrowserUseSubagent",
    "        getPersistImage: () => host.persistImage,",
    "        getPersistImage: () => host.persistImage,\n        seatKey: host.resolveBoxId(),",
    1,
    "stable employee Computer seat key",
  );
  text = replaceAllExactInRegion(
    text,
    "      createScreenshotTool(remoteBoxResourceAccessor, {",
    "\n  if (!host.isSubagentRunner && host.remoteBoxHasDesktop && host.getRemoteBoxAvailable() && host.boxHandoff",
    "        getPersistImage: () => host.persistImage\n      })",
    "        getPersistImage: () => host.persistImage,\n        seatKey: host.resolveBoxId(),\n      })",
    1,
    "stable employee Screenshot seat key",
  );
  }
  text = patchHostDirectLocalComputerSource(text);
  if (SUPPORTED.version === "0.18.0") {
  text = replaceOnce(
    text,
    "  if (host.isComputerUseSubagent && host.remoteBoxHasDesktop && host.getRemoteBoxAvailable()) {",
    '  if ((host.isComputerUseSubagent || (!host.isSubagentRunner && !host.isSharedRoomRunner && process.env.GROK_BOT_USE_LOCAL_COMPUTER === "1")) && host.remoteBoxHasDesktop && host.getRemoteBoxAvailable()) {',
    "direct local Computer availability",
  );
  text = replaceOnce(
    text,
    '    const browserUseOffered = host.isBrowserUseSubagentEnabled?.() === true;\n    return [\n      "## The box desktop",\n      ...browserUseOffered ? [',
    `    const browserUseOffered = host.isBrowserUseSubagentEnabled?.() === true;
    const directLocalComputerOffered = process.env.GROK_BOT_USE_LOCAL_COMPUTER === "1" && host.remoteBoxHasDesktop && host.getRemoteBoxAvailable();
    return [
      "## The box desktop",
      ...directLocalComputerOffered ? [
        "You have Computer and the read-only Screenshot on your own employee browser seat. Use Computer directly for browser and desktop work, including public web research; do not substitute Shell curl, Python networking, or a background computerUse task when Computer is listed.",
        "Computer follows the app's real per-action computer policy. If an action needs approval, the app presents the real Computer approval card. Do not invent an approval, ask only in prose, or tell the user to change Agent execution, Shell, vendor-computer, or another unrelated permission.",
        "A denied Shell call does not mean browser access is blocked. Continue through Computer, inspect the returned screenshot after each material action, and verify the destination or result before reporting success."
      ] : browserUseOffered ? [`,
    "direct local Computer guidance",
  );
  text = replaceOnce(
    text,
    '    const remoteBox = extensions.api("forever-box").box;',
    '    const remoteBox = process.env.GROK_BOT_USE_LOCAL_COMPUTER === "1" ? localExec.box : extensions.api("forever-box").box;',
    "local employee computer",
  );
  text = replaceOnce(
    text,
    "      isBrowserUseSubagentEnabled: () => experiments.isBrowserUseSubagentEnabled(),",
    '      isBrowserUseSubagentEnabled: () => process.env.GROK_BOT_USE_LOCAL_COMPUTER === "1" ? false : experiments.isBrowserUseSubagentEnabled(),',
    "browser subagent isolation",
  );
  }
  verifyCoworkerHostBehaviorSource(text);
  verifyBrowserSeatLifecycleSource(text);
  verifyClosedSessionDeletionSource(text);
  verifyHostComputerSeatRoutingSource(text);
  verifyComputerResultEvidenceSource(text);
  verifyParallelGroupDispatchSource(text);

  fs.writeFileSync(file, text, "utf8");
}

function formatRenderer(file) {
  const cli = require.resolve("prettier/bin/prettier.cjs");
  const result = childProcess.spawnSync(
    process.execPath,
    [cli, "--write", file],
    {
      encoding: "utf8",
      windowsHide: true,
      env: { ...process.env, ELECTRON_RUN_AS_NODE: "1" },
    },
  );
  if (result.status !== 0)
    throw new Error(
      `Renderer formatting failed: ${result.stderr || result.stdout}`,
    );
}

function patchRenderer(root, viewToken, viewPort) {
  const rendererAssets = resolveRendererAssetPaths(root);
  const renderer = rendererAssets.entryFile;
  formatRenderer(renderer);
  formatRenderer(rendererAssets.settingsFile);
  let text = fs.readFileSync(renderer, "utf8");

  const onboardingGate = uniqueFunctionRegion(
    text,
    [
      "isOnboardingSeen()",
      "isSignedIn()",
      "countAgents()",
      'gate: "onboarding"',
    ],
    "onboarding gate",
  );
  const onboardingGateName = functionName(onboardingGate, "onboarding gate");
  text = replaceFunction(
    text,
    [
      "isOnboardingSeen()",
      "isSignedIn()",
      "countAgents()",
      'gate: "onboarding"',
    ],
    `async function ${onboardingGateName}(n) {
  // The vendor sign-in gates xAI services. This derived app uses only the
  // user-owned local Codex route, so open the genuine workspace shell without
  // fabricating a vendor session or touching the original installation.
  try {
    if (await n.countAgents() > 0) n.markOnboardingSeen();
  } catch {}
  return { kind: "landed", gate: "shell", sessionFact: true, provisional: false };
}`,
    "onboarding gate",
  );
  text = replaceOnce(
    text,
    '    noteSignedOut: (d) => u({ kind: "signed-out", accountSlot: d }),',
    "    noteSignedOut: () => {},",
    "vendor logout onboarding transition",
  );
  text = replaceOnce(
    text,
    '    forceOnboarding: () => u({ kind: "force-onboarding" }),',
    "    forceOnboarding: () => {},",
    "vendor forced onboarding transition",
  );
  if (SUPPORTED.version === "0.24.0") {
    const shellRegion = uniqueFunctionRegion(
      text,
      ["onboardingRunId", "completeOnboarding", '=== "onboarding"', "presentation:"],
      "0.24 workspace shell selection",
    );
    const shellPattern = /children:\s*[A-Za-z_$][\w$]* === "onboarding"\s*\? [A-Za-z_$][\w$]*\.jsx\([^\n]+\)\s*:\s*([A-Za-z_$][\w$]*\.jsx\([A-Za-z_$][\w$]*, \{\}\))/;
    const shellMatch = shellPattern.exec(shellRegion.source);
    if (!shellMatch)
      throw new Error("Patch anchor not found: 0.24 original workspace shell selection");
    const patchedShell = shellRegion.source.replace(
      shellPattern,
      `children: ${shellMatch[1]} /* Open Bot local workspace shell */`,
    );
    text =
      text.slice(0, shellRegion.start) + patchedShell + text.slice(shellRegion.end);
  } else {
    text = replaceOnce(
      text,
      `          children:
            e === "onboarding"
              ? p.jsx(eDn, { onComplete: s, presentation: lzn }, t)
              : p.jsx(Gzn, {}),`,
      `          children: p.jsx(Gzn, {}),`,
      "original workspace shell selection",
    );
  }
  const rendererAuthRegion = uniqueFunctionRegion(
    text,
    [
      "async getCursorAuthStatus(t)",
      "async loginCursor(t)",
      "async cancelCursorLogin(t)",
      "async logoutCursor(t)",
    ],
    "renderer auth adapter",
  );
  text =
    text.slice(0, rendererAuthRegion.start) +
    `function codexLocalAuthIdentity() {
  return {
    kind: "logged-in",
    authId: "codex-bot-local",
    name: "Open Bot",
    displayName: "Open Bot",
    email: null,
    isAnysphereUser: false,
  };
}
` +
    text.slice(rendererAuthRegion.start);
  const rendererAuthName = functionName(
    uniqueFunctionRegion(
      text,
      [
        "async getCursorAuthStatus(t)",
        "async loginCursor(t)",
        "async cancelCursorLogin(t)",
        "async logoutCursor(t)",
      ],
      "renderer auth adapter",
    ),
    "renderer auth adapter",
  );
  text = replaceFunction(
    text,
    [
      "async getCursorAuthStatus(t)",
      "async loginCursor(t)",
      "async cancelCursorLogin(t)",
      "async logoutCursor(t)",
    ],
    `function ${rendererAuthName}(n) {
  void n;
  const unavailable = async () => ({
    ok: false,
    message: "Vendor account services are disabled in Open Bot local-only mode.",
  });
  return {
    async getCursorAuthStatus(t) {
      fn(t);
      // This is a renderer-only local identity slot. It unlocks the stock
      // roster and composer without creating or claiming an xAI session.
      return codexLocalAuthIdentity();
    },
    async loginCursor(t) {
      fn(t);
      return codexLocalAuthIdentity();
    },
    async addCursorAccount(t) {
      fn(t);
      return codexLocalAuthIdentity();
    },
    async switchCursorAccount(t, s) {
      fn(s);
      return codexLocalAuthIdentity();
    },
    async listCursorAccounts(t) {
      fn(t);
      return {
        accounts: [
          {
            id: "codex-bot-local",
            name: "Open Bot",
          },
        ],
        activeAccountId: "codex-bot-local",
        corrupt: false,
      };
    },
    async cancelCursorLogin(t) {
      fn(t);
      return codexLocalAuthIdentity();
    },
    async logoutCursor(t) {
      fn(t);
      return codexLocalAuthIdentity();
    },
    async updateCursorAccountName(t, s) {
      fn(s);
      return { ...codexLocalAuthIdentity(), name: t.name, displayName: t.name };
    },
    async getCursorAvatar(t) {
      fn(t);
      return null;
    },
    async getCursorWeeklyUsage(t) {
      fn(t);
      return null;
    },
    async getCursorUsageSummary(t) {
      fn(t);
      return null;
    },
    async getCursorPrReviewPreferences(t) {
      fn(t);
      return { user: void 0, team: void 0 };
    },
    async getCursorPrivacyModeEnabled(t) {
      fn(t);
      return true;
    },
    async getSandAccess(t) {
      fn(t);
      return { state: "granted", reason: "none" };
    },
    async getSandAccessFresh(t) {
      fn(t);
      return { state: "granted", reason: "none" };
    },
    async getSandMachines(t) {
      fn(t);
      return null;
    },
    async updateSandMachineLabel(t, s) {
      fn(s);
      return null;
    },
    async invokeCursorDashboardAction(t, s) {
      fn(s);
      return unavailable(t);
    },
    async cancelCursorSandTrial(t) {
      fn(t);
      return unavailable();
    },
  };
}`,
    "local frontend identity adapter",
  );
  if (SUPPORTED.version === "0.24.0") {
    const authState = uniqueFunctionRegion(
      text,
      ["n.getCursorAuthStatus()", "ingestStatus:", '"auth-sign-in"'],
      "renderer auth state",
    );
    let localAuthState = authState.source.replace(
      /status: [A-Za-z_$][\w$]*,(\s+avatarDataUrl: null,\s+error: null,\s+)isLoaded: !1,/,
      "status: codexLocalAuthIdentity(),$1isLoaded: !0,",
    );
    const ingestPattern = /ingestStatus: \(([A-Za-z_$][\w$]*)\) => \{\n/;
    const ingestMatch = ingestPattern.exec(localAuthState);
    if (!ingestMatch || localAuthState === authState.source)
      throw new Error("Patch anchor not found: renderer synthetic auth state");
    localAuthState = localAuthState.replace(
      ingestPattern,
      `ingestStatus: (${ingestMatch[1]}) => {\n      ${ingestMatch[1]} = codexLocalAuthIdentity();\n`,
    );
    text =
      text.slice(0, authState.start) +
      localAuthState +
      text.slice(authState.end);
  }
  if (SUPPORTED.version === "0.18.0") {
    text = replaceOnce(
      text,
      "tBn();",
      "/* Renderer Sentry is disabled in the Open Bot local-only build. */",
      "renderer telemetry isolation",
    );
  }
  const pauseGate = uniqueFunctionRegion(
    text,
    ["sand_client_pause"],
    "local computer setup gate",
  );
  const pauseGateName = functionName(pauseGate, "local computer setup gate");
  text = replaceFunction(
    text,
    ["sand_client_pause"],
    `function ${pauseGateName}() {\n  // sand_client_pause belongs to vendor computer setup, which is disabled locally.\n  return false;\n}`,
    "local computer setup bypass",
  );

  const pluginSidebar = uniqueFunctionRegion(
    text,
    ["sand-agents-sidebar__plugins-entry", "onOpenPlugins"],
    "plugin sidebar entry",
  );
  let connectedAppsSidebar;
  if (SUPPORTED.version === "0.24.0") {
    const localizedPluginLabel = /children:\s*[A-Za-z_$][\w$]*\.jsx\([A-Za-z_$][\w$]*,\s*\{\s*id:\s*"ohUJJM"\s*\}\)/;
    if (!localizedPluginLabel.test(pluginSidebar.source))
      throw new Error("Patch anchor not found: 0.24 connected apps sidebar label");
    connectedAppsSidebar = pluginSidebar.source.replace(
      localizedPluginLabel,
      'children: "Connected apps"',
    );
  } else {
    connectedAppsSidebar = replaceOnce(
      pluginSidebar.source,
      '"Plugins"',
      '"Connected apps"',
      "connected apps sidebar label",
    );
  }
  const stockPluginClick = connectedAppsSidebar.includes("onClick:t")
    ? "onClick:t"
    : "onClick: t";
  connectedAppsSidebar = replaceOnce(
    connectedAppsSidebar,
    stockPluginClick,
    `${stockPluginClick.slice(0, stockPluginClick.indexOf("t"))}() => globalThis.OpenBotConnectedApps?.open?.()`,
    "connected apps sidebar action",
  );
  text =
    text.slice(0, pluginSidebar.start) +
    connectedAppsSidebar +
    text.slice(pluginSidebar.end);

  if (SUPPORTED.version === "0.18.0") {
  const pluginOverlayOpeners = [
    {
      needles: [
        "focusPlugin: { pluginId: n, arrival: e }",
        "Rme.open(Uf.plugins(",
      ],
      parameters: "n, e",
      body: "  void n;\n  void e;",
      label: "focused plugin overlay opener",
    },
    {
      needles: ["Rme.open(Uf.plugins());"],
      parameters: "",
      body: "",
      label: "plugin overlay opener",
    },
    {
      needles: ["focusWorkflowId: n", "Rme.open(Uf.plugins("],
      parameters: "n = null",
      body: "  void n;",
      label: "workflow overlay opener",
    },
    {
      needles: ["focusServerId: n", "Rme.open(Uf.plugins("],
      parameters: "n",
      body: "  void n;",
      label: "MCP server overlay opener",
    },
    {
      needles: ["focusBrowseQuery: n", "Rme.open(Uf.plugins("],
      parameters: "n",
      body: "  void n;",
      label: "plugin browse overlay opener",
    },
  ];
  for (const opener of pluginOverlayOpeners) {
    const region = uniqueFunctionRegion(text, opener.needles, opener.label);
    const name = functionName(region, opener.label);
    const body = opener.body.length === 0 ? "" : `\n${opener.body}`;
    text = replaceFunction(
      text,
      opener.needles,
      `function ${name}(${opener.parameters}) {\n  // Vendor plugin overlays are disabled in the local-only build.${body}\n}`,
      opener.label,
    );
  }
  const pluginReferenceRouter = uniqueFunctionRegion(
    text,
    ['n.startsWith("mcp-install:")', 'n.startsWith("mcp:")'],
    "plugin reference router",
  );
  const pluginReferenceRouterName = functionName(
    pluginReferenceRouter,
    "plugin reference router",
  );
  text = replaceFunction(
    text,
    ['n.startsWith("mcp-install:")', 'n.startsWith("mcp:")'],
    `function ${pluginReferenceRouterName}(n, e) {\n  // Transcript references cannot reopen the disabled vendor plugin overlay.\n  void n;\n  void e;\n}`,
    "plugin reference router",
  );
  text = replaceAllExactInFunction(
    text,
    ['id: "sand.openTools"', 'id: "sand.openWorkflows"'],
    `        {
          id: "sand.openTools",
          label: "Customize",
          hotkey: "mod+shift+m",
          isEnabledInContentEditable: !0,
          run: uSe,
        },
`,
    "",
    1,
    "global plugin action",
  );
  text = replaceAllExactInFunction(
    text,
    ['id: "sand.openWorkflows"', 'id: "sand.focusInput"'],
    `        {
          id: "sand.openWorkflows",
          label: "Skills",
          hotkey: "mod+shift+w",
          isEnabledInContentEditable: !0,
          run: () => A0t(),
        },
`,
    "",
    1,
    "global workflow action",
  );
  }

  let previewRegion = uniqueFunctionRegion(
    text,
    ["sand-computer-preview__frame", "isStatusUnavailable", "subjectLabel"],
    "computer preview",
  );
  const jsxRuntime = previewRegion.source.match(
    /return[\s\S]{0,500}?([$A-Za-z_][$\w]*)\.jsxs\("div"/,
  )?.[1];
  if (!jsxRuntime)
    throw new Error("Computer preview JSX runtime anchor not found");
  if (text.includes("GBJsxRuntime"))
    throw new Error("Computer preview JSX runtime alias is already present");
  const component =
    `const GBJsxRuntime = ${jsxRuntime};\n` +
    fs
    .readFileSync(
      path.join(PROJECT_ROOT, "src", "renderer", "live-seat-component.jsfrag"),
      "utf8",
    )
    .replace(/^\uFEFF/, "")
    .replaceAll("__CODEX_VIEW_PORT__", String(viewPort))
    .replace(/\bT\./g, "S.")
    .replace(/\bh\./g, "GBJsxRuntime.");
  text =
    text.slice(0, previewRegion.start) +
    component +
    text.slice(previewRegion.start);
  previewRegion = uniqueFunctionRegion(
    text,
    ["sand-computer-preview__frame", "isStatusUnavailable", "subjectLabel"],
    "computer preview",
  );
  const previewStart = previewRegion.source.indexOf(
    "              style: { aspectRatio:",
  );
  const previewCloseMarker = "\n              ],\n            }),";
  const previewClose = previewRegion.source.indexOf(
    previewCloseMarker,
    previewStart,
  );
  if (previewStart < 0 || previewClose < 0)
    throw new Error("Computer preview patch anchors not found");
  const previewEnd = previewClose + "\n              ],".length;
  const patchedPreview =
    previewRegion.source.slice(0, previewStart) +
    `              style: { aspectRatio: "1280 / 800" },\n              children: [${jsxRuntime}.jsx(GBLiveSeat, { agentId: n, subjectLabel: r })],` +
    previewRegion.source.slice(previewEnd);
  text =
    text.slice(0, previewRegion.start) +
    patchedPreview +
    text.slice(previewRegion.end);
  if (SUPPORTED.version === "0.24.0") {
    text = replaceOnceInFunction(
      text,
      ["function zKn", "openBox: n.openBox", "handBack: n.handBack", "dismiss: n.dismiss"],
      "openBox: n.openBox",
      "openBox: GBOpenComputer",
      "0.24 computer handoff card local-seat opener",
    );
  } else {
    text = replaceOnce(
      text,
      "jbn(t, { openBox: n.openBox, handBack: n.handBack, dismiss: n.dismiss });",
      "jbn(t, { openBox: GBOpenComputer, handBack: n.handBack, dismiss: n.dismiss });",
      "computer handoff card local-seat opener",
    );
  }

  if (SUPPORTED.version === "0.24.0") {
    text = replaceOnce(
      text,
      `const $ts = [
  {
    id: "general",
    label: { id: "Weq9zb" },
    icon: "settings-gear",
    entrypoint: G5t,
  },
  { id: "usage", label: { id: "6BjldL" }, icon: "chart-bars", entrypoint: W5t },
  {
    id: "beta",
    label: { id: "qIrtcK" },
    icon: "cloud-download",
    entrypoint: V5t,
  },
];`,
      `const $ts = [
  {
    id: "general",
    label: { id: "Weq9zb" },
    icon: "settings-gear",
    entrypoint: G5t,
  },
];`,
      "0.24 settings navigation",
    );
  } else {
    text = replaceOnce(
      text,
      `const wDn = [
  { id: "general", label: "General", icon: "settings-gear" },
  { id: "usage", label: "Usage & Billing", icon: "chart-bars" },
  { id: "beta", label: "Updates", icon: "cloud-download" },
];`,
      'const wDn = [{ id: "general", label: "General", icon: "settings-gear" }];',
      "settings navigation",
    );
  }
  if (SUPPORTED.version === "0.18.0") {
    text = replaceOnceInFunction(
      text,
      [
        "windowWidth: window.innerWidth",
        "sidebar: m",
        "paneWidth: u",
        "S.useSyncExternalStore(EDn",
      ],
      "    h = S.useSyncExternalStore(EDn, () =>\n      uan({ windowWidth: window.innerWidth, sidebar: m, paneWidth: u }),\n    ),",
      "    h =\n      S.useSyncExternalStore(EDn, () =>\n        uan({ windowWidth: window.innerWidth, sidebar: m, paneWidth: u }),\n      ) || !0,",
      "narrow live pane",
    );
  }

  if (SUPPORTED.version === "0.24.0") {
    text = replaceOnceInFunction(
      text,
      ['id: "overlay:plugins"', 'id: "sand.commandPalette"', "composerActions:"],
      'label: ke._({ id: "ohUJJM" }),',
      'label: "Connected apps",',
      "0.24 connected apps palette label",
    );
    text = replaceOnceInFunction(
      text,
      ['id: "overlay:plugins"', 'id: "sand.commandPalette"', "composerActions:"],
      "run: o,",
      "run: () => globalThis.OpenBotConnectedApps?.open?.(),",
      "0.24 connected apps palette action",
    );
  } else {
  const pluginCommandRegion = uniqueFunctionRegion(
    text,
    ['id: "overlay:plugins"', 'label: "Jump to"', "composerActions:"],
    "plugin command",
  );
  const pluginCommandStart = pluginCommandRegion.source.indexOf(
    '        {\n          id: "overlay:plugins",',
  );
  const pluginCommandEnd = pluginCommandRegion.source.indexOf(
    "        ...NDn",
    pluginCommandStart,
  );
  if (pluginCommandStart < 0 || pluginCommandEnd < 0)
    throw new Error("Plugin command patch anchors not found");
  const patchedPluginCommands =
    pluginCommandRegion.source.slice(0, pluginCommandStart) +
    pluginCommandRegion.source.slice(pluginCommandEnd);
  text =
    text.slice(0, pluginCommandRegion.start) +
    patchedPluginCommands +
    text.slice(pluginCommandRegion.end);
  }
  text = patchRendererIntroductionFailureRecoverySource(text);
  text = patchRendererComposerIdentitySource(text);
  verifyRendererIntroductionFailureRecoverySource(text);
  verifyLiveSeatAliasIsolationSource(text);
  verifyRendererRuntimeBindingsSource(text);
  fs.writeFileSync(renderer, text, "utf8");

  const settingsView = rendererAssets.settingsFile;
  const settingsText = patchSettingsViewSource(
    fs.readFileSync(settingsView, "utf8"),
  );
  fs.writeFileSync(settingsView, settingsText, "utf8");

  const htmlFile = rendererAssets.htmlFile;
  let html = fs.readFileSync(htmlFile, "utf8");
  html = replaceOnce(
    html,
    "connect-src 'self' ws: sand-media:;",
    `connect-src 'self' http://127.0.0.1:${viewPort} ws: sand-media:;`,
    "loopback CSP",
  );
  const entryScript = `<script type="module" crossorigin src="./assets/${path.basename(renderer)}"></script>`;
  html = replaceOnce(
    html,
    entryScript,
    `<script type="module" src="./codex-ui.js"></script>\n    ${entryScript}`,
    "Codex UI module",
  );
  fs.writeFileSync(htmlFile, html, "utf8");

  let codexUi = fs.readFileSync(
    path.join(PROJECT_ROOT, "src", "renderer", "codex-ui.js"),
    "utf8",
  );
  codexUi =
    'globalThis.__SENTRY__RENDERER_INIT__ = true; // Open Bot local-only: block renderer telemetry bootstrap.\n' +
    codexUi;
  if (
    !codexUi.includes("__CODEX_VIEW_TOKEN__") ||
    !codexUi.includes("__CODEX_VIEW_PORT__")
  ) {
    throw new Error("Renderer connection placeholder is missing");
  }
  const providerIcons = Object.freeze({
    __OPEN_BOT_ICON_CODEX__: "openai-codex.png",
    __OPEN_BOT_ICON_CLAUDE__: "anthropic-claude.png",
    __OPEN_BOT_ICON_KIMI__: "moonshot-kimi.png",
    __OPEN_BOT_ICON_XAI__: "xai.png",
    __OPEN_BOT_ICON_VERTEX__: "google-vertex.png",
    __OPEN_BOT_ICON_OPENROUTER__: "openrouter.png",
  });
  for (const [placeholder, filename] of Object.entries(providerIcons)) {
    if (codexUi.split(placeholder).length !== 2)
      throw new Error(
        `Renderer provider icon placeholder is missing or ambiguous: ${placeholder}`,
      );
    codexUi = codexUi.replace(
      placeholder,
      pngDataUri(path.join(PROJECT_ROOT, "assets", "provider-icons", filename)),
    );
  }
  writeText(
    path.join(root, "dist", "renderer", "codex-ui.js"),
    codexUi
      .replaceAll("__CODEX_VIEW_TOKEN__", viewToken)
      .replaceAll("__CODEX_VIEW_PORT__", String(viewPort)),
  );
}

async function main() {
  const args = parseArgs(process.argv.slice(2));
  const sourceAsar = path.resolve(args["source-asar"] || "");
  const targetAsar = path.resolve(args["target-asar"] || "");
  const runtimeConfig = path.resolve(args["runtime-config"] || "");
  if (
    !fs.existsSync(sourceAsar) ||
    !targetAsar ||
    !fs.existsSync(runtimeConfig)
  ) {
    throw new Error(
      "Usage: patch-app.cjs --source-asar <original app.asar> --target-asar <patched app.asar> --runtime-config <runtime.json>",
    );
  }
  const sourceHash = sha256(sourceAsar);
  if (sourceHash !== SUPPORTED.appAsarSha256) {
    throw new Error(
      `Unsupported app.asar (${sourceHash}). This release supports Grok Bot ${SUPPORTED.version} only.`,
    );
  }
  const runtime = readJson(runtimeConfig);
  if (!/^[A-Za-z0-9_-]{24,}$/.test(runtime.viewToken || ""))
    throw new Error("runtime.json contains an invalid viewToken");
  if (
    !Number.isInteger(runtime.viewPort) ||
    runtime.viewPort < 1024 ||
    runtime.viewPort > 65535
  ) {
    throw new Error("runtime.json contains an invalid viewPort");
  }

  const temporaryRoot = fs.mkdtempSync(
    path.join(os.tmpdir(), "codex-bot-patch-"),
  );
  const extracted = path.join(temporaryRoot, "app");
  fs.mkdirSync(extracted);
  try {
    asar.extractAll(sourceAsar, extracted);
    applyBranding(extracted);
    patchPackage(extracted);
    patchElectronMain(extracted);
    patchLocalExec(extracted);
    patchHost(extracted);
    patchRenderer(extracted, runtime.viewToken, runtime.viewPort);
    verifyLocalAuthIsolation(extracted);
    verifyPatchedJavaScriptSyntax(extracted);
    fs.mkdirSync(path.dirname(targetAsar), { recursive: true });
    await asar.createPackageWithOptions(extracted, targetAsar, {
      unpackDir: "{dist/deps,dist/native}",
    });
    process.stdout.write(
      `${JSON.stringify({ ok: true, sourceHash, targetHash: sha256(targetAsar), version: SUPPORTED.version })}\n`,
    );
  } finally {
    if (temporaryRoot.startsWith(os.tmpdir() + path.sep))
      fs.rmSync(temporaryRoot, { recursive: true, force: true });
  }
}

if (require.main === module) {
  main().catch((error) => {
    process.stderr.write(`${error.stack || error.message || error}\n`);
    process.exitCode = 1;
  });
}

module.exports = {
  patchHostAgentIdentitySource,
  patchWindowsAppUserModelIdSource,
  patchRendererIntroductionFailureRecoverySource,
  patchRendererComposerIdentitySource,
  patchSettingsViewSource,
  replaceFunction,
  verifyCoworkerHostBehaviorSource,
  verifyBrowserSeatLifecycleSource,
  verifyClosedSessionDeletionSource,
  verifyHostComputerSeatRoutingSource,
  verifyComputerResultEvidenceSource,
  verifyParallelGroupDispatchSource,
  verifyHostAgentIdentitySource,
  verifyHostLocalOnlySource,
  verifyLocalExecComputerIsolationSource,
  verifyLocalAuthIsolationSources,
  verifyLiveSeatAliasIsolationSource,
  verifyRendererIntroductionFailureRecoverySource,
  verifyRendererComposerIdentitySource,
  verifyRendererRuntimeBindingsSource,
  verifySettingsViewSource,
};
