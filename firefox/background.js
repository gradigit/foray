// Pushes a snapshot of open tabs to Foray's native helper whenever tabs change,
// and switches tabs on request. Event driven: no timers while nothing changes.
"use strict";
const HOST = "foray_tabs";
let port = null;
let pending = null;
let retry = 1000;

function connect() {
  port = browser.runtime.connectNative(HOST);
  port.onMessage.addListener(async (msg) => {
    if (msg && typeof msg.activate === "number") {
      try {
        const tab = await browser.tabs.update(msg.activate, { active: true });
        await browser.windows.update(tab.windowId, { focused: true });
      } catch (e) {
        schedule();
      }
    }
  });
  port.onDisconnect.addListener(() => {
    port = null;
    setTimeout(connect, retry);
    retry = Math.min(retry * 2, 60000);
  });
  retry = 1000;
  schedule();
}

// Coalesce bursts (page loads fire many updates) into one snapshot.
function schedule() {
  if (pending) return;
  pending = setTimeout(send, 150);
}

async function send() {
  pending = null;
  if (!port) return;
  const tabs = await browser.tabs.query({});
  port.postMessage({
    tabs: tabs.map((t) => ({ id: t.id, w: t.windowId, title: t.title || t.url || "", url: t.url || "" })),
  });
}

for (const ev of [browser.tabs.onCreated, browser.tabs.onRemoved, browser.tabs.onAttached, browser.tabs.onDetached, browser.tabs.onMoved]) {
  ev.addListener(schedule);
}
browser.tabs.onUpdated.addListener(schedule, { properties: ["title", "url"] });
connect();
