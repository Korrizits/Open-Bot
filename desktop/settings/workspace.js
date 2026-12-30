"use strict";
function showWorkspace(page) {
  if (!state) return;
  const draft = page?.draft?.id === state.selected ? page.draft : null;
  if (typeof page === "object") page = page.view;
  if (page === "models") {
    edit(
      (state.models.length === 1 &&
        (!state.windows ||
          (builtIn(state.modelId) && Object.keys(accounts).length))) ||
        !state.models.some((m) => m.id === state.modelId)
        ? null
        : state.modelId,
    );
    return;
  }
  cancelLogin();
  $("modelPage").hidden = true;
  $("workspace").hidden = false;
  revision++;
  $("key").value = "";
  current = null;
  list();
  for (const item of document.querySelectorAll("[data-page]"))
    item.setAttribute("aria-current", item.dataset.page === page);
  const container = $("workspace");
  container.scrollTop = 0;
  container.replaceChildren();
  container.dataset.view = page;
  delete container.dataset.editing;
  function add(parent, tag, text, cls) {
    const el = document.createElement(tag);
    if (text) el.textContent = text;
    if (cls) el.className = cls;
    parent.append(el);
    return el;
  }
  const heading = add(
    container,
    "h1",
    {
      bot: "Bot instructions",
      results: "Files & replies",
      library: "Memory & skills",
      group: "New group",
      routines: "Routines",
      privacy: "Privacy & data",
    }[page],
  );
  const info = add(container, "p");
  const form = add(container, "section");
  const result = add(container, "p");
  result.setAttribute("role", "status");
  const row = add(container, "footer");
  const button = (el, text, run, cls) => {
    const b = add(el, "button", text, cls);
    b.onclick = async () => {
      b.disabled = true;
      result.textContent = "";
      try {
        await run();
      } catch (e) {
        result.textContent = e.message;
      } finally {
        b.disabled = false;
      }
    };
    return b;
  };
  function text(parent, title, tag = "input") {
    const label = add(parent, "label", title);
    return add(label, tag);
  }
  async function request(action, options) {
    const response = await window.models.request(action, options);
    if (response.error) throw Error(response.error);
    state = response.state;
    list();
    return response;
  }
  const id = state.selected;
  const bot = state.bots.find((b) => b.id === id);
  if (page === "privacy") {
    info.textContent = bot
      ? "Messages for " +
        bot.name +
        " go to " +
        (state.recipients || "the members you choose") +
        "."
      : "Your local workspace is on this computer.";
    const sections = [
      [
        "Local files",
        "Chats, drafts, instructions and attachments are ordinary files in your user profile. Saved API keys use the operating system’s protected storage.",
      ],
      [
        "What you send",
        "Your selected providers receive recent chat history and submitted files. Group members see earlier replies. Changing models can share earlier messages with a new provider.",
      ],
      [
        "Voice and browser",
        "Speech recognition runs on this computer. Page excerpts go to the model when you review and send them. Temporary sessions clear on close. Saved sessions keep site data for this chat until you choose Saved then Clear and switch or delete the chat.",
      ],
    ];
    for (const [name, detail] of sections) {
      const card = add(form, "div", null, "info");
      add(card, "strong", name);
      add(card, "p", detail);
    }
    button(row, "Show local files", () => request("reveal", {}));
    add(row, "span");
    if (bot)
      button(
        row,
        "Export this chat…",
        async () => {
          const reply = await request("export", { id });
          if (reply.saved)
            result.textContent =
              "Saved a text copy with attachment names. Attached files stay in the local workspace.";
        },
        "primary",
      );
    return;
  }
  if (page !== "group" && !bot) {
    info.textContent = "Select a bot in the sidebar first.";
    return;
  }
  if (page === "results") {
    heading.textContent = "Files & replies";
    info.textContent =
      "Save a reply from " +
      bot.name +
      " or download a copy of an attachment. Files are prepared on this computer.";
    const currentRevision = revision;
    window.models
      .request("results", { id })
      .then((data) => {
        if (currentRevision !== revision) return;
        if (data.error) {
          result.textContent = data.error;
          return;
        }
        if (data.replies.length) {
          const choice = text(form, "Reply", "select");
          for (const r of data.replies) {
            const when = new Date(r.time).toLocaleString(undefined, {
              month: "short",
              day: "numeric",
              hour: "numeric",
              minute: "2-digit",
            });
            choice.append(
              new Option(
                when +
                  " · " +
                  (r.sender || bot.name) +
                  " · " +
                  r.sample.replace(/\s+/g, " ").slice(0, 64),
                r.id,
              ),
            );
          }
          const preview = add(form, "div", null, "reply-preview");
          choice.onchange = () => {
            preview.textContent = data.replies[choice.selectedIndex].sample;
          };
          choice.onchange();
          const pair = add(form, "div", null, "pair");
          const filename = text(pair, "File name");
          filename.maxLength = 80;
          filename.value = draft?.filename || data.name;
          const format = text(pair, "Format", "select");
          for (const [key, title] of Object.entries(data.formats))
            format.append(new Option(title + " (." + key + ")", key));
          format.value = draft?.format || "md";
          const bar = add(form, "div", null, "row library");
          const hint = add(bar, "span", null, "notice");
          format.onchange = () => {
            hint.textContent =
              format.value === "xlsx"
                ? "Exports the first Markdown table. Cells are saved as text."
                : "Only the selected reply will be saved.";
          };
          format.onchange();
          button(
            bar,
            "Save reply…",
            async () => {
              const reply = await request("saveResult", {
                id,
                entryId: choice.value,
                filename: filename.value,
                format: format.value,
              });
              result.textContent = reply.saved ? "Reply saved." : "";
            },
            "primary",
          );
        } else add(form, "p", "Completed model replies will appear here.");
        if (data.files.length) {
          add(form, "strong", "Recent attachments");
          for (const file of data.files) {
            const bar = add(form, "div", null, "row library");
            add(bar, "span", file.name);
            button(bar, "Save a copy…", async () => {
              const reply = await request("saveResult", {
                id,
                entryId: file.message,
                position: file.position,
              });
              result.textContent = reply.saved ? "File saved." : "";
            });
          }
        }
      })
      .catch(() => {
        result.textContent = "Couldn’t load this conversation.";
      });
    return;
  }
  if (page === "library") {
    if (!state.library || !bot || bot.isGroup) {
      info.textContent =
        "Open a bot’s individual chat to manage memories and skills.";
      return;
    }
    heading.textContent = "Memory & skills · " + bot.name;
    info.textContent =
      "Saved memories go to this bot’s selected model. Skills are shared instructions you can enable per bot and run by name. Keep passwords and keys out of both.";
    const { notes, skills, useMemoryInGroups } = state.library;
    async function commit(input) {
      await request("library", { id, ...input });
      showWorkspace("library");
    }
    const edit = (skill, old) => {
      container.dataset.editing = "true";
      form.replaceChildren();
      row.replaceChildren();
      heading.textContent =
        (old ? "Edit " : "New ") + (skill ? "skill" : "memory");
      let name;
      if (skill) {
        name = text(form, "Skill name");
        name.maxLength = 64;
        name.placeholder = "Weekly brief";
        name.value = old?.name || "";
      }
      const area = text(
        form,
        skill ? "Instructions" : "What should this bot remember?",
        "textarea",
      );
      area.rows = 8;
      area.maxLength = skill ? 6000 : 1200;
      area.value = old?.body || "";
      area.placeholder = skill
        ? "Summarize progress, flag risks and name the next owner."
        : "I prefer examples in Swift.";
      if (skill)
        add(
          form,
          "p",
          "Saving enables this skill for " +
            bot.name +
            ". Other bots will need to enable an edited skill again.",
        );
      button(row, "Cancel", () => showWorkspace("library"));
      add(row, "span");
      button(
        row,
        skill ? "Save skill" : "Save memory",
        () =>
          commit({
            action: skill ? "skill" : "note",
            text: area.value,
            key: old?.id,
            name: name?.value,
          }),
        "primary",
      );
      (name || area).focus();
    };
    const header = (label, action, skill) => {
      const line = add(form, "div", null, "row library");
      add(line, "strong", label);
      add(line, "span");
      button(line, action, () => edit(skill));
    };
    function item(data, skill) {
      const card = add(form, "div", null, "routine");
      if (skill) add(card, "strong", data.name);
      add(card, "p", data.body, "note");
      const bar = add(card, "div", null, "row");
      if (skill)
        button(bar, data.enabled ? "Disable" : "Enable", () =>
          commit({ action: "enable", key: data.id, value: !data.enabled }),
        );
      add(bar, "span");
      button(bar, "Edit", () => edit(skill, data));
      button(
        bar,
        skill ? "Delete" : "Forget",
        () => {
          bar.replaceChildren();
          add(
            bar,
            "span",
            skill ? "Remove from every bot?" : "Remove this memory?",
          );
          button(bar, "Cancel", () => showWorkspace("library"));
          button(
            bar,
            "Remove",
            () => commit({ action: skill ? "delete" : "forget", key: data.id }),
            "danger",
          );
        },
        "danger",
      );
    }
    header("Memories", "Add memory", false);
    if (!notes.length)
      add(
        form,
        "p",
        "Say “Remember that I prefer short replies” in chat, or add a memory here.",
      );
    const line = add(form, "label", null, "flag");
    const box = add(line, "input");
    box.type = "checkbox";
    box.checked = useMemoryInGroups;
    box.onchange = () =>
      commit({ action: "groups", value: box.checked }).catch((e) => {
        box.checked = useMemoryInGroups;
        result.textContent = e.message;
      });
    add(line, "span", "Let this bot use its memories in group conversations");
    for (const note of notes) item(note, false);
    header("Skills", "New skill", true);
    if (!skills.length)
      add(
        form,
        "p",
        "Create a skill called Weekly brief, then send “Use Weekly brief” with your notes.",
      );
    for (const skill of skills) item(skill, true);
    return;
  }
  if (page === "bot") {
    info.textContent =
      "Describe how " +
      bot.name +
      " should work. These instructions go to its selected model with every message.";
    const area = text(form, "Instructions", "textarea");
    area.placeholder =
      "For example, review my notes, flag open questions and keep replies concise.";
    area.rows = 7;
    area.value = bot.instructions || "";
    const actions = add(form, "div", null, "row");
    const manage = async (action) => {
      const { changed } = await request(action, { id });
      if (changed) window.close();
    };
    if (!bot.isGroup)
      button(actions, "Duplicate Bot…", () => manage("duplicate"));
    button(actions, "Reset conversation…", () => manage("reset"), "danger");
    area.maxLength = 6000;
    add(row, "span");
    button(
      row,
      "Save instructions",
      async () => {
        await request("instructions", { id, text: area.value });
        result.textContent = "Saved for " + bot.name + ".";
      },
      "primary",
    );
  } else if (page === "group") {
    info.textContent =
      "Each selected bot replies in sequence. Group messages, attachments and earlier replies go to the members’ selected providers.";
    const name = text(form, "Group name");
    name.placeholder = "Project team";
    name.maxLength = 100;
    const members = add(form, "section", null, "members");
    const options = [];
    for (const b of state.bots.filter((b) => !b.isGroup)) {
      const item = add(members, "label", null, "member");
      const box = add(item, "input");
      box.type = "checkbox";
      box.value = b.id;
      box.checked = b.id === id;
      add(item, "b", b.name);
      add(item, "span", b.model);
      options.push(box);
    }
    if (options.length < 2) {
      result.textContent =
        "Create at least two bots using the + button in the sidebar.";
      return;
    }
    add(row, "span");
    button(
      row,
      "Create group",
      async () => {
        const memberIds = options.filter((v) => v.checked).map((v) => v.value);
        if (memberIds.length < 2 || memberIds.length > 6)
          throw Error("Select two to six bots.");
        if (!name.value.trim()) throw Error("Give the group a name.");
        await request("group", { memberIds, name: name.value.trim() });
        window.close();
      },
      "primary",
    );
  } else if (page === "routines") {
    heading.textContent = "Routines · " + bot.name;
    info.textContent =
      "Runs in local time while this computer is awake and Open Bot is open. Each run sends the prompt and recent chat history to " +
      (state.recipients || "the selected model") +
      " and may incur a charge.";
    const routines = state.routines.filter((r) => r.agentId === id);
    const editor = (old, proposal) => {
      const fields = old || proposal;
      container.dataset.editing = "true";
      form.replaceChildren();
      row.replaceChildren();
      result.textContent = "";
      const name = text(form, "Name");
      name.value = fields?.name ?? "";
      name.placeholder = "Daily check-in";
      name.maxLength = 100;
      const prompt = text(form, "Prompt", "textarea");
      prompt.value = fields?.prompt ?? "";
      prompt.rows = 5;
      prompt.maxLength = 6000;
      const pair = add(form, "div", null, "pair");
      const days = text(pair, "Repeat", "select");
      for (const [key, title] of [
        ["*", "Every day"],
        ["1-5", "Weekdays"],
        ...[
          "Sunday",
          "Monday",
          "Tuesday",
          "Wednesday",
          "Thursday",
          "Friday",
          "Saturday",
        ].map((v, i) => [String(i), v]),
      ])
        days.append(new Option(title, key));
      const time = text(pair, "At");
      time.type = "time";
      time.value = "09:00";
      if (fields) {
        const [min, h, , , d] = fields.schedule.split(" ");
        days.value = d;
        time.value = h.padStart(2, "0") + ":" + min.padStart(2, "0");
      }
      if (old)
        button(
          row,
          "Delete",
          async () => {
            if (confirm("Delete this routine?")) {
              await request("deleteAgentAutomation", {
                id,
                automationId: old.id,
              });
              showWorkspace(page);
            }
          },
          "danger",
        );
      add(row, "span");
      button(row, "Cancel", () => showWorkspace(page));
      button(
        row,
        "Save routine",
        async () => {
          if (!name.value.trim() || !prompt.value.trim() || !time.value)
            throw Error("Enter a name, a prompt and a time.");
          const [h, m] = time.value.split(":").map(Number);
          const spec = {
            name: name.value.trim(),
            prompt: prompt.value.trim(),
            trigger: {
              type: "cron",
              schedule: [m, h, "*", "*", days.value].join(" "),
            },
          };
          await request(
            old ? "updateAgentAutomation" : "createAgentAutomation",
            { id, spec, automationId: old?.id },
          );
          showWorkspace(page);
        },
        "primary",
      );
    };
    if (draft) {
      editor(null, draft);
      return;
    }
    if (!routines.length)
      add(
        form,
        "p",
        "Try “Every weekday at 9 AM, plan my day” in chat, or choose New routine.",
        "info",
      );
    for (const { automation: a } of routines) {
      const panel = add(form, "div", null, "routine");
      add(panel, "strong", a.name);
      add(
        panel,
        "p",
        a.triggerDescription +
          " · " +
          (a.isEnabled
            ? "Next " + new Date(a.nextRunAt).toLocaleString()
            : "Paused"),
      );
      add(panel, "p", a.prompt);
      if (a.pauseReason) add(panel, "p", a.pauseReason);
      const r = add(panel, "div", null, "row");
      if (a.runs[0]) add(r, "small", "Last run · " + a.runs[0].status);
      add(r, "span");
      button(r, "Edit", () => editor(a));
      button(r, a.isEnabled ? "Pause" : "Resume", async () => {
        await request("setAgentAutomationEnabled", {
          id,
          automationId: a.id,
          isEnabled: !a.isEnabled,
        });
        showWorkspace(page);
      });
      button(r, "Run now", async () => {
        await request("runAgentAutomationNow", { id, automationId: a.id });
        showWorkspace(page);
      });
    }
    add(row, "span");
    button(row, "New routine", () => editor(), "primary");
  }
}
for (const button of document.querySelectorAll("[data-page]"))
  button.onclick = () => showWorkspace(button.dataset.page);
window.models.onPage(showWorkspace);
