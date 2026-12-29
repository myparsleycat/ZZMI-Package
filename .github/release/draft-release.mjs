import { execFileSync } from "node:child_process";
import { createHash } from "node:crypto";
import { appendFileSync, copyFileSync, readFileSync, renameSync } from "node:fs";
import { basename, join } from "node:path";
import { fileURLToPath } from "node:url";

const root = fileURLToPath(new URL("../../", import.meta.url));
const outputDir = join(process.env.RUNNER_TEMP, "release");
const releasesPath = `repos/${process.env.GITHUB_REPOSITORY}/releases`;
const versionSubject = "zzmi-package-release-version";

function archiveName(version, releases) {
  const { requires } = JSON.parse(readFileSync(join(root, "compatibility.json"), "utf8"));
  const protectedName = requires.length > 0 || releases.some(({ assets }) =>
    assets.some(({ name }) => name.endsWith("-nhd.zip")));
  return `ZZMI-PACKAGE-v${version}${protectedName ? "-nhd" : ""}.zip`;
}

async function checkDraft(releases, version, sha) {
  const tag = `v${version}`;
  const draft = releases.find(({ tag_name }) => tag_name === tag);
  if (draft && (!draft.draft || draft.target_commitish !== sha)) {
    throw new Error(`${tag} is published or targets another commit: ${draft.html_url}`);
  }
  const repo = `repos/${process.env.GITHUB_REPOSITORY}`;
  const refs = await github(`${repo}/git/matching-refs/tags/${tag}`);
  if (refs.some(({ ref }) => ref === `refs/tags/${tag}`)) {
    if (!draft || (await github(`${repo}/commits/refs/tags/${tag}`)).sha !== sha) {
      throw new Error(`Tag ${tag} does not belong to this draft.`);
    }
  }
  const archive = archiveName(version, releases);
  if (draft?.assets.some(({ name }) => name.endsWith(".zip") && name !== archive)) {
    throw new Error(`Conflicting package in draft ${tag}.`);
  }
  return draft;
}

const bundleName = (version) => `ZZMI-PACKAGE-v${version}.sigstore.json`;

function git(...args) {
  return execFileSync("git", args, { cwd: root, encoding: "utf8" }).trim();
}

function report(message) {
  console.log(message);
  if (process.env.GITHUB_STEP_SUMMARY) {
    appendFileSync(process.env.GITHUB_STEP_SUMMARY, `${message}\n`);
  }
}

function setOutputs(outputs) {
  const lines = Object.entries(outputs).map(([name, value]) => `${name}=${value}\n`);
  appendFileSync(process.env.GITHUB_OUTPUT, lines.join(""));
}

async function github(path, method = "GET", body, headers = {}) {
  const response = await fetch(new URL(path, `${process.env.GITHUB_API_URL}/`), {
    method,
    headers: {
      Accept: "application/vnd.github+json",
      Authorization: `Bearer ${process.env.GITHUB_TOKEN}`,
      "Content-Type": "application/json",
      ...headers,
    },
    body,
  });
  if (!response.ok) {
    throw new Error(`GitHub ${method} ${path} failed (${response.status}): ${await response.text()}`);
  }
  if (response.status !== 204) {
    return response.json();
  }
}

async function listReleases() {
  const releases = [];
  for (let page = 1; ; page++) {
    const batch = await github(`${releasesPath}?per_page=100&page=${page}`);
    releases.push(...batch);
    if (batch.length < 100) {
      return releases;
    }
  }
}

function sha256(data) {
  return createHash("sha256").update(data).digest("hex");
}

function requireAttested(bundle, version, archive, declaration) {
  const statement = JSON.parse(Buffer.from(bundle.dsseEnvelope.payload, "base64").toString("utf8"));
  for (const { name, digest } of [archive, declaration, { name: versionSubject, digest: `sha256:${sha256(version)}` }]) {
    const hash = statement.subject.find((subject) => subject.name === name)?.digest?.sha256;
    if (!hash || digest !== `sha256:${hash}`) {
      throw new Error(`${bundleName(version)} does not attest ${name}.`);
    }
  }
}

async function completeDraft(release, version, archiveName) {
  const uploaded = (name) => release?.assets.find((asset) =>
    asset.name === name && asset.state === "uploaded" && asset.size > 0);
  const archive = uploaded(archiveName);
  const declaration = uploaded("compatibility.json");
  const bundle = uploaded(bundleName(version));
  if (!archive || !declaration || !bundle) return false;
  const data = await github(`${releasesPath}/assets/${bundle.id}`, "GET", undefined, { Accept: "application/octet-stream" });
  requireAttested(data, version, archive, declaration);
  return true;
}

function requireWorkflowCommit() {
  const sha = process.env.GITHUB_SHA;
  if (git("rev-parse", "HEAD") !== sha) {
    throw new Error(`The checkout is not the workflow commit ${sha}.`);
  }
  return sha;
}

async function plan() {
  const sha = requireWorkflowCommit();
  const version = process.env.VERSION;
  if (!/^(0|[1-9][0-9]*)\.[0-9]\.[0-9]\.[1-9][0-9]*$/.test(version)) {
    throw new Error("Expected an upstream version and a positive fork revision.");
  }
  const releases = await listReleases();
  const release = await checkDraft(releases, version, sha);
  const archive = archiveName(version, releases);
  if (await completeDraft(release, version, archive)) {
    report(`Draft already has all assets: ${release.html_url}`);
    setOutputs({ version: "" });
    return;
  }
  const python = process.platform === "win32" ? "python" : "python3";
  execFileSync(python, ["-I", join(root, "scripts", "package_release.py"), version, "--output-dir", outputDir],
    { stdio: "inherit" });
  const compatibility = join(outputDir, "compatibility.json");
  execFileSync(python, ["-I", join(root, "scripts", "release_compatibility.py"),
    process.env.GITHUB_REPOSITORY, version, compatibility], { stdio: "inherit" });
  if (archive.endsWith("-nhd.zip")) {
    renameSync(join(outputDir, `ZZMI-PACKAGE-v${version}.zip`), join(outputDir, archive));
  }
  setOutputs({ version, archive: join(outputDir, archive), compatibility, "version-file": join(outputDir, versionSubject) });
}

async function publish() {
  const sha = requireWorkflowCommit();
  const version = process.env.RELEASE_VERSION;
  if (!version || !process.env.ATTESTATION_BUNDLE) {
    throw new Error("RELEASE_VERSION and ATTESTATION_BUNDLE must be set.");
  }
  const gitTag = `v${version}`;
  const releases = await listReleases();
  let release = await checkDraft(releases, version, sha);
  const archive = join(outputDir, archiveName(version, releases));
  const notice = archive.endsWith("-nhd.zip") ? `Use a compatibility-aware Nahida Desktop build to install ${basename(archive)}.\n\n` : "";
  const compatibility = join(outputDir, "compatibility.json");
  const bundle = join(outputDir, bundleName(version));
  copyFileSync(process.env.ATTESTATION_BUNDLE, bundle);
  const asset = (path) => ({ name: basename(path), digest: `sha256:${sha256(readFileSync(path))}` });
  requireAttested(JSON.parse(readFileSync(bundle, "utf8")), version, asset(archive), asset(compatibility));

  try {
    release ??= await github(releasesPath, "POST", JSON.stringify({
      tag_name: gitTag,
      target_commitish: sha,
      name: `ZZMI ${gitTag}`,
      body: notice + `Based on ZZMI ${version.split(".").slice(0, 3).join(".")}.`,
      draft: true,
    }));

    // Remove the old bundle first so a partial upload cannot pass the retry check.
    const uploadUrl = release.upload_url.split("{")[0];
    const assets = [[archive, "application/zip"], [compatibility, "application/json"], [bundle, "application/json"]];
    for (const [path] of assets.toReversed()) {
      const existing = release.assets?.find((asset) => asset.name === basename(path));
      if (existing) {
        await github(`${releasesPath}/assets/${existing.id}`, "DELETE");
      }
    }
    for (const [path, contentType] of assets) {
      const name = basename(path);
      const url = new URL(uploadUrl);
      url.searchParams.set("name", name);
      const data = readFileSync(path);
      const uploaded = await github(url, "POST", data, { "Content-Type": contentType });
      if (uploaded.name !== name || uploaded.state !== "uploaded" || uploaded.digest !== `sha256:${sha256(data)}`) {
        throw new Error(`Upload verification failed for ${name}.`);
      }
    }
    report(`Draft release ${gitTag} with ${basename(archive)}, compatibility and provenance: ${release.html_url}`);
  } catch (error) {
    if (release) {
      console.error(`Draft release: ${release.html_url}`);
    }
    throw error;
  }
}

const commands = { plan, publish };
const command = commands[process.argv[2]];
try {
  if (!command) {
    throw new Error(`Usage: draft-release.mjs ${Object.keys(commands).join(" | ")}`);
  }
  await command();
} catch (error) {
  console.error(error.message);
  process.exitCode = 1;
}
