(() => {
  const repo = window.LITEOS_GITHUB_REPO || "";
  const iso = document.getElementById("iso-link");
  const sha = document.getElementById("sha-link");
  const status = document.getElementById("release-status");
  if (!repo || repo.includes("YOUR_GITHUB_USERNAME") || repo === "") {
    status.textContent = "Site setup needed: edit site/config.js and set LITEOS_GITHUB_REPO.";
    iso.classList.add("disabled");
    iso.setAttribute("aria-disabled", "true");
    sha.href = "#";
    return;
  }
  const base = `https://github.com/${repo}/releases/latest/download`;
  iso.href = `${base}/LiteOS-1.0-amd64.iso`;
  iso.textContent = "Download ISO ↓";
  iso.classList.remove("disabled");
  iso.removeAttribute("aria-disabled");
  sha.href = `${base}/LiteOS-1.0-amd64.iso.sha256`;
  status.textContent = "Downloads are served from the latest published GitHub Release.";
})();
