// Points the download buttons at the newest desktop beta, so the page never needs editing for a new version.
// If GitHub doesn't answer, they stay as links to the releases page.
try {
  const reply = await fetch("https://api.github.com/repos/jayfruechte/decentral-ia/releases?per_page=20", { signal: AbortSignal.timeout(10_000) });
  if (!reply.ok) throw Error(reply.status);
  const newest = (await reply.json()).find((r) => !r.draft && r.tag_name.startsWith("desktop-"));
  for (const link of document.querySelectorAll("[data-file]")) {
    const file = newest?.assets.find((a) => a.name.includes(link.dataset.file));
    if (file) link.href = file.browser_download_url;
    else if (link.classList.contains("button")) link.replaceWith(Object.assign(document.createElement("strong"), { textContent: "Coming soon" }));
  }
} catch (e) {
  console.error("releases", e);
}
