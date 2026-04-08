async function loadAnalysis() {
  const response = await fetch("/api/analysis", { cache: "no-store" });
  if (!response.ok) {
    throw new Error("Unable to load analysis data.");
  }

  return response.json();
}

function metric(label, value) {
  return `<div class="metric"><span>${label}</span><strong>${value}</strong></div>`;
}

function renderSummary(data) {
  const cards = document.getElementById("summaryCards");
  cards.innerHTML = [
    { label: "Sample Videos", value: data.videos.length },
    { label: "Total Sheets", value: data.totalSheets ?? 0 },
    { label: "Shift Reset", value: data.shiftResetTime },
    { label: "Idle Alert", value: `${data.idleStopSeconds}s` }
  ].map(item => `
    <article class="card">
      <span>${item.label}</span>
      <strong>${item.value}</strong>
    </article>
  `).join("");
}

function renderRules(data) {
  const rules = document.getElementById("rules");
  rules.innerHTML = `
    <div class="rule-grid">
      <div class="rule">
        <strong>Productivity Unit</strong>
        <p>1 sheet processed per unload-load cycle.</p>
      </div>
      <div class="rule">
        <strong>Loading Logic</strong>
        <p>Partial placement on the bed is treated as loading in progress.</p>
      </div>
      <div class="rule">
        <strong>Stop Logic</strong>
        <p>Raise unproductive stop after ${data.idleStopSeconds} seconds with no machine activity and no operator activity.</p>
      </div>
      <div class="rule">
        <strong>Unknown Person</strong>
        <p>Flag when more than 2 moving figures are detected near the machine.</p>
      </div>
      <div class="rule wide">
        <strong>Sample Folder</strong>
        <p>${data.sampleFolder}</p>
      </div>
    </div>
  `;
}

function renderVideos(data) {
  const host = document.getElementById("videos");
  const template = document.getElementById("videoTemplate");
  const videos = Array.isArray(data.videos) ? data.videos : (data.videos ? [data.videos] : []);
  host.innerHTML = "";

  videos.forEach(video => {
    const node = template.content.cloneNode(true);
    node.querySelector(".video-title").textContent = video.fileName;
    node.querySelector(".video-path").textContent = video.fullPath;
    node.querySelector(".status-pill").textContent = video.finalStatus;
    node.querySelector(".metrics").innerHTML = [
      metric("Duration", `${video.durationSeconds}s`),
      metric("Sheets", video.sheetCount),
      metric("Max Moving Blobs", video.maxMovingBlobs)
    ].join("");

    const events = node.querySelector(".events");
    if (!video.events.length) {
      events.innerHTML = `<p class="empty">No major events were detected in this clip.</p>`;
    } else {
      events.innerHTML = video.events.map(event => `
        <div class="event">
          <span>${event.second}s</span>
          <strong>${event.type.replaceAll("_", " ")}</strong>
          <p>${event.description}</p>
        </div>
      `).join("");
    }

    host.appendChild(node);
  });
}

async function refreshAnalysis() {
  const button = document.getElementById("refreshButton");
  button.disabled = true;
  button.textContent = "Refreshing...";
  try {
    await fetch("/api/refresh", { cache: "no-store" });
    await boot();
  } finally {
    button.disabled = false;
    button.textContent = "Refresh Analysis";
  }
}

async function boot() {
  const data = await loadAnalysis();
  renderSummary(data);
  renderRules(data);
  renderVideos(data);
}

document.getElementById("refreshButton").addEventListener("click", refreshAnalysis);
boot().catch(error => {
  document.body.innerHTML = `<main class="shell"><section class="panel"><h2>Dashboard Error</h2><p>${error.message}</p></section></main>`;
});
