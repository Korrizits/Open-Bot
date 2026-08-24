"use strict";

const assert = require("node:assert/strict");
const path = require("node:path");
const test = require("node:test");

const root = path.resolve(__dirname, "..");
const {
  patchRendererIntroductionFailureRecoverySource,
  verifyRendererIntroductionFailureRecoverySource,
} = require(path.join(root, "scripts", "patch-app.cjs"));

const stockIntroductionFailureEffect = `function bns(n) {
  const {
      phases: e,
    } = n,
    {
      pendingAgentCreation: v,
      closeNewChat: T,
      clearNewChatRecipients: x,
    } = e,
    z = [],
    V = mft();
  void T;
  void x;
  nr(() => {},
    nr(() => {
      for (const Ce of z) fns(Ce) && V.clearAwaitingFirstMessage(Ce.agentId);
    }));
  return { creationScreen: null };
}`;

test("a failed automatic introduction releases only its matching creation row", () => {
  const patched = patchRendererIntroductionFailureRecoverySource(
    `before\n${stockIntroductionFailureEffect}\nafter`,
  );

  assert.match(
    patched,
    /V\.clearAwaitingFirstMessage\(Ce\.agentId\);[\s\S]*v\?\.agentId === Ce\.agentId && OpenBotCancelPendingCreation\(\);/,
  );
  assert.doesNotThrow(() =>
    verifyRendererIntroductionFailureRecoverySource(patched),
  );
  assert.throws(
    () => verifyRendererIntroductionFailureRecoverySource(stockIntroductionFailureEffect),
    /introduction failure recovery|matching pending creation/,
  );
});
