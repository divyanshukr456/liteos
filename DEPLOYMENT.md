# LiteOS website + ISO release deployment

The repository now includes a static download website in `site/` and two GitHub Actions workflows:

- `deploy-pages.yml` publishes the website to GitHub Pages when `site/` changes on `main` or `master`.
- `release.yml` builds the bootable ISO on an Ubuntu 24.04 GitHub runner and attaches the ISO plus its SHA-256 checksum to a GitHub Release when you push a `v*` tag.

## One-time setup

1. Push this repository to GitHub.
2. Edit `site/config.js` and set `window.LITEOS_GITHUB_REPO` to `OWNER/REPOSITORY`.
3. In GitHub, open **Settings → Pages** and select **GitHub Actions** as the build/deployment source.
4. Commit and push the changes to `main` (or `master`). Wait for **Deploy LiteOS website** to finish. The Pages URL appears in the workflow deployment summary and Settings → Pages.

## Build and publish the ISO

From your local clone:

```bash
git tag v1.0.0
git push origin v1.0.0
```

The **Build and publish LiteOS ISO** workflow builds the image, verifies the generated checksum, and publishes both files as release assets. The website download links point to the latest GitHub Release automatically.

You can also run the workflow manually from **Actions → Build and publish LiteOS ISO → Run workflow**. A manual run publishes a uniquely named `manual-build-N` release; prefer a version tag for public releases.

## Important hosting limit

GitHub Release assets have a per-file size limit. If the resulting ISO exceeds the current GitHub limit, upload the ISO to object storage such as Cloudflare R2 or Amazon S3 and update the links in `site/app.js`. Keep the checksum alongside the ISO. GitHub Pages is for the website, not for hosting a multi-gigabyte ISO.

## Verify the download

On Linux:

```bash
sha256sum -c LiteOS-1.0-amd64.iso.sha256
```

On Windows PowerShell:

```powershell
Get-FileHash .\LiteOS-1.0-amd64.iso -Algorithm SHA256
```

Compare the displayed hash with the contents of the downloaded `.sha256` file.
