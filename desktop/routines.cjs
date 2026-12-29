"use strict";
const { randomUUID } = require("node:crypto");
const { string } = require("./store.cjs");

// Use the Mac's calendar, including local DST transitions. A repeated wall-clock
// minute is one occurrence. Missed runs are skipped rather than replayed.
function nextRun(schedule, now) {
  const match = /^([0-5]?\d) ([01]?\d|2[0-3]) \* \* (\*|1-5|[0-6])$/.exec(
    schedule,
  );
  if (!match) throw Error("Choose a daily, weekday or weekly time.");
  for (let offset = 0; offset <= 8; offset++) {
    const next = new Date(now);
    next.setDate(next.getDate() + offset);
    next.setHours(Number(match[2]), Number(match[1]), 0, 0);
    const dow = next.getDay();
    if (
      match[3] !== "*" &&
      (match[3] === "1-5" ? dow === 0 || dow === 6 : dow !== Number(match[3]))
    )
      continue;
    if (next.getTime() > now) return next.getTime();
  }
  throw Error("Could not calculate the next occurrence.");
}

// A natural-language schedule is only a draft. The user still sees the full
// prompt, local clock and model destinations before saving it in Routines.
function routineDraft(input) {
  const match = input
    .trim()
    .match(
      /^(?:please\s+)?(?:(remind me|schedule|\/routine)\s+)?(daily|weekdays|every\s+(?:day|weekday|monday|tuesday|wednesday|thursday|friday|saturday|sunday))\s+(?:at\s+)?(\d{1,2})(?::(\d\d))?\s*(am|pm)?\b[\s,:-]+([\s\S]+)$/i,
    );
  if (!match) return null;
  let [, mode, period, hour, minute, meridian, task] = match;
  hour = Number(hour);
  minute = Number(minute || 0);
  if (hour > 23 || minute > 59 || (meridian && (!hour || hour > 12)))
    throw Error("Enter a valid local time, such as 9:30 AM.");
  if (meridian) hour = (hour % 12) + (meridian.toLowerCase() === "pm" ? 12 : 0);
  const repeat = period.toLowerCase().replace(/^every\s+/, "");
  const day = repeat.startsWith("weekday")
    ? "1-5"
    : repeat === "daily" || repeat === "day"
      ? "*"
      : String(
          [
            "sunday",
            "monday",
            "tuesday",
            "wednesday",
            "thursday",
            "friday",
            "saturday",
          ].indexOf(repeat),
        );
  const reminder =
    mode?.toLowerCase() === "remind me" || /^remind me\b/i.test(task);
  task = string(task, 5900)
    .replace(/^(?:remind me\s+)?(?:to\s+)?/i, "")
    .trim();
  if (!task) throw Error("Include a reminder or a prompt for the bot.");
  return {
    name: task.split("\n")[0].slice(0, 80),
    prompt: reminder ? "Send this reminder now: " + task : task,
    schedule: [minute, hour, "*", "*", day].join(" "),
  };
}
class Routines {
  constructor(store, coordinator, clock = Date.now) {
    this.db = store.db;
    this.c = coordinator;
    this.clock = clock;
    this.db.exec(
      "CREATE TABLE IF NOT EXISTS routines(id TEXT PRIMARY KEY,bot TEXT NOT NULL REFERENCES bots(id) ON DELETE CASCADE,body TEXT NOT NULL)",
    );
    for (const { agentId, automation: a } of this.list()) {
      const run = a.runs[0];
      if (run?.status === "running") {
        run.status = "failed";
        run.finishedAt = this.clock();
        run.detail = "Open Bot closed during this run.";
        this.write(agentId, a);
      }
    }
  }
  list(id) {
    const rows = id
      ? this.db.prepare("SELECT * FROM routines WHERE bot=?").all(id)
      : this.db.prepare("SELECT * FROM routines").all();
    return rows.map((r) => ({
      agentId: r.bot,
      automation: JSON.parse(r.body),
    }));
  }
  all(id) {
    return this.list(id).map((r) => r.automation);
  }
  write(id, a) {
    this.db
      .prepare(
        "INSERT INTO routines VALUES(?,?,?) ON CONFLICT(id) DO UPDATE SET body=excluded.body WHERE bot=excluded.bot",
      )
      .run(a.id, id, JSON.stringify(a));
    this.notify(id);
  }
  notify(id) {
    this.c.emit("agents-automation", {
      agentId: id,
      automations: this.all(id),
    });
    this.c.emit("agents-automations-changed", { agentId: id });
    this.c.notify("routines", id);
  }
  find(id, key) {
    const a = this.all(id).find((a) => a.id === key);
    if (!a) throw Error("This routine no longer exists.");
    return a;
  }
  call(method, { id, automationId, spec, isEnabled }) {
    if (method === "listAllAutomations") return this.list();
    if (method === "getAgentAutomations") return this.all(id);
    this.c.store.bot(id);
    if (method === "deleteAgentAutomation") {
      this.db
        .prepare("DELETE FROM routines WHERE bot=? AND id=?")
        .run(id, automationId);
      this.notify(id);
    } else if (method === "runAgentAutomationNow") {
      this.run(id, this.find(id, automationId), true);
    } else if (method === "setAgentAutomationEnabled") {
      const a = this.find(id, automationId);
      a.isEnabled = isEnabled === true;
      if (a.isEnabled) {
        a.route = this.c.store.destinations(id).route;
        delete a.pauseReason;
      }
      a.nextRunAt = a.isEnabled ? nextRun(a.schedule, this.clock()) : null;
      this.write(id, a);
    } else if (
      method === "createAgentAutomation" ||
      method === "updateAgentAutomation"
    ) {
      const prev =
        method === "updateAgentAutomation" ? this.find(id, automationId) : null;
      if (!prev && this.list().length >= 100)
        throw Error("This workspace already has 100 routines.");
      if (spec?.trigger?.type !== "cron")
        throw Error("Only scheduled routines are supported.");
      const schedule = string(spec.trigger.schedule, 48);
      const next = nextRun(schedule, this.clock());
      const enabled = spec.isEnabled ?? prev?.isEnabled ?? true;
      const [min, hour, , , day] = schedule.split(" ");
      const when =
        day === "*"
          ? "Daily"
          : day === "1-5"
            ? "Weekdays"
            : [
                "Sunday",
                "Monday",
                "Tuesday",
                "Wednesday",
                "Thursday",
                "Friday",
                "Saturday",
              ][Number(day)];
      this.write(id, {
        id: prev?.id ?? randomUUID(),
        name: string(spec.name, 100),
        prompt: string(spec.prompt, 6000),
        trigger: { type: "cron", schedule },
        schedule,
        triggerDescription:
          when + " at " + hour.padStart(2, "0") + ":" + min.padStart(2, "0"),
        isEnabled: enabled,
        route: this.c.store.destinations(id).route,
        provenance: "local",
        createdAt: prev?.createdAt ?? this.clock(),
        lastRunAt: prev?.lastRunAt ?? null,
        nextRunAt: enabled ? next : null,
        runs: prev?.runs ?? [],
        filePath: "",
      });
    } else throw Error("Unsupported routine action.");
    return this.all(id);
  }
  tick() {
    const now = this.clock();
    for (const { agentId, automation: a } of this.list()) {
      if (!a.isEnabled) continue;
      if (this.c.store.destinations(agentId).route !== a.route) {
        a.isEnabled = false;
        a.nextRunAt = null;
        a.pauseReason =
          "The model or group changed. Review the recipients before resuming.";
        this.write(agentId, a);
        continue;
      }
      if (a.nextRunAt > now) continue;
      if (now - a.nextRunAt >= 60000) {
        a.nextRunAt = nextRun(a.schedule, now);
        this.write(agentId, a);
      } else if (!this.c.active.has(agentId)) {
        try {
          this.run(agentId, a, false);
        } catch {
          a.nextRunAt = nextRun(a.schedule, now);
          a.runs = [
            {
              id: randomUUID(),
              startedAt: now,
              finishedAt: now,
              trigger: "scheduled",
              status: "failed",
              detail: "Unable to start a model request.",
            },
            ...a.runs,
          ].slice(0, 20);
          this.write(agentId, a);
        }
      }
    }
  }
  run(id, a, manual) {
    if (this.c.active.has(id))
      throw Error("This bot is busy. Try again when its reply is complete.");
    const now = this.clock();
    const key = manual ? randomUUID() : a.id + "-" + a.nextRunAt;
    const run = {
      id: key,
      startedAt: now,
      trigger: manual ? "manual" : "scheduled",
      status: "running",
      finishedAt: null,
    };
    this.c.send({
      agentId: id,
      clientNonce: "routine-" + key,
      prompt: a.prompt,
    });
    const job = this.c.active.get(id);
    if (!job) {
      run.status = "failed";
      run.detail =
        "Already accepted before a restart. Skipped duplicate request.";
      run.finishedAt = now;
    }
    a.lastRunAt = now;
    if (!manual) a.nextRunAt = nextRun(a.schedule, now);
    a.runs = [run, ...a.runs].slice(0, 20);
    this.write(id, a);
    job?.done
      .then(() => {
        if (this.c.closed) return;
        const current = this.all(id).find((r) => r.id === a.id);
        const outcome = current?.runs.find((r) => r.id === key);
        if (!outcome) return;
        outcome.finishedAt = this.clock();
        outcome.status =
          job.abort.signal.aborted || job.failed ? "failed" : "succeeded";
        this.write(id, current);
      })
      .catch(() =>
        this.c.notify("error", "Couldn’t record the routine result."),
      );
  }
}
module.exports = { Routines, nextRun, routineDraft };
