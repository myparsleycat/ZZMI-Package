import { execFileSync } from "node:child_process";
import { createHash } from "node:crypto";
import { appendFileSync, copyFileSync, readFileSync, renameSync } from "node:fs";
import { join } from "node:path";
import { fileURLToPath } from "node:url";

const root = fileURLToPath(new URL("../../", import.meta.url));
const outputDir = join(process.env.RUNNER_TEMP, "release");
const releasesPath = `repos/${process.env.GITHUB_REPOSITORY}/releases`;
const versionSubject = "zzmi-package-release-version";

function releaseFiles(version, releases) {
  const { requires } = JSON.parse(readFileSync(join(root, "compatibility.json"), "utf8"));
  const protectedName = requires.length > 0 || releases.some(({ assets }) =>
    assets.some(({ name }) => name.endsWith("-nhd.zip")));
  const depsVersion = git("show", "HEAD:Dependency/VERSION");
  if (!/^(?:0|[1-9]\d*)(?:\.(?:0|[1-9]\d*)){2}$/.test(depsVersion)) {
    throw new Error("Dependency/VERSION must contain a version in X.Y.Z format.");
  }
  return {
    archive: `ZZMI-PACKAGE-v${version}${protectedName ? "-nhd" : ""}.zip`,
    dependencies: `ZZMI-DEPS-v${depsVersion}.zip`,
    compatibility: "compatibility.json",
    manifest: "dependencies.json",
  };
}

async function checkDraft(releases, version, sha, files) {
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
  if (draft?.assets.some(({ name }) => name.endsWith(".zip") && !Object.values(files).includes(name))) {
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

function requireAttested(bundle, version, assets) {
  const statement = JSON.parse(Buffer.from(bundle.dsseEnvelope.payload, "base64").toString("utf8"));
  for (const { name, digest } of [...assets, { name: versionSubject, digest: `sha256:${sha256(version)}` }]) {
    const hash = statement.subject.find((subject) => subject.name === name)?.digest?.sha256;
    if (!hash || digest !== `sha256:${hash}`) {
      throw new Error(`${bundleName(version)} does not attest ${name}.`);
    }
  }
}

async function completeDraft(release, version, files) {
  const uploaded = (name) => release?.assets.find((asset) =>
    asset.name === name && asset.state === "uploaded" && asset.size > 0);
  const assets = Object.values(files).map(uploaded);
  const bundle = uploaded(bundleName(version));
  if (!bundle || assets.some((asset) => !asset)) return false;
  const data = await github(`${releasesPath}/assets/${bundle.id}`, "GET", undefined, { Accept: "application/octet-stream" });
  requireAttested(data, version, assets);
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
  const files = releaseFiles(version, releases);
  const release = await checkDraft(releases, version, sha, files);
  if (await completeDraft(release, version, files)) {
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
  if (files.archive.endsWith("-nhd.zip")) {
    renameSync(join(outputDir, `ZZMI-PACKAGE-v${version}.zip`), join(outputDir, files.archive));
  }
  setOutputs({
    version,
    ...Object.fromEntries(Object.entries(files).map(([key, name]) => [key, join(outputDir, name)])),
    "version-file": join(outputDir, versionSubject),
  });
}

async function publish() {
  const sha = requireWorkflowCommit();
  const version = process.env.RELEASE_VERSION;
  if (!version || !process.env.ATTESTATION_BUNDLE) {
    throw new Error("RELEASE_VERSION and ATTESTATION_BUNDLE must be set.");
  }
  const gitTag = `v${version}`;
  const releases = await listReleases();
  const files = releaseFiles(version, releases);
  let release = await checkDraft(releases, version, sha, files);
  const notice = files.archive.endsWith("-nhd.zip") ? `Use a compatibility-aware Nahida Desktop build to install ${files.archive}.\n\n` : "";
  const bundle = bundleName(version);
  copyFileSync(process.env.ATTESTATION_BUNDLE, join(outputDir, bundle));
  const readAsset = (name) => {
    const data = readFileSync(join(outputDir, name));
    return { name, data, digest: `sha256:${sha256(data)}` };
  };
  const assets = Object.values(files).map(readAsset);
  const provenance = readAsset(bundle);
  requireAttested(JSON.parse(provenance.data.toString("utf8")), version, assets);

  const deps = assets.find(({ name }) => name === files.dependencies);
  const conflict = releases.find((other) => other !== release && other.assets.some(
    ({ name, digest }) => name === deps.name && digest !== deps.digest));
  if (conflict) {
    throw new Error(`Update Dependency/VERSION. The digest of ${deps.name} does not match ${conflict.tag_name}.`);
  }

  try {
    release ??= await github(releasesPath, "POST", JSON.stringify({
      tag_name: gitTag,
      target_commitish: sha,
      name: `ZZMI ${gitTag}`,
      body: notice + `Based on ZZMI ${version.split(".").slice(0, 3).join(".")}.\n\n` +
        `Optional dependencies are in \`${files.dependencies}\`. See \`dependencies.json\` for supported APIs. ` +
        "Copy the required folders into Mods and keep one enabled copy of each.",
      draft: true,
    }));

    // Remove the old bundle first so a partial upload cannot pass the retry check.
    const uploadUrl = release.upload_url.split("{")[0];
    const uploads = [...assets, provenance];
    for (const { name } of uploads.toReversed()) {
      const existing = release.assets?.find((asset) => asset.name === name);
      if (existing) {
        await github(`${releasesPath}/assets/${existing.id}`, "DELETE");
      }
    }
    for (const { name, data, digest } of uploads) {
      const contentType = name.endsWith(".zip") ? "application/zip" : "application/json";
      const url = new URL(uploadUrl);
      url.searchParams.set("name", name);
      const uploaded = await github(url, "POST", data, { "Content-Type": contentType });
      if (uploaded.name !== name || uploaded.state !== "uploaded" || uploaded.digest !== digest) {
        throw new Error(`Upload verification failed for ${name}.`);
      }
    }
    report(`Draft release ${gitTag} with ${uploads.map(({ name }) => name).join(", ")}: ${release.html_url}`);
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
