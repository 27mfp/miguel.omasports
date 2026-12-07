#!/usr/bin/env node
import assert from "node:assert/strict"
import { chmodSync, existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, symlinkSync, writeFileSync } from "node:fs"
import { spawnSync } from "node:child_process"
import { userInfo } from "node:os"
import { join } from "node:path"
import { fileURLToPath } from "node:url"
import { fixtureBytes } from "./fixture-io.mjs"
import {
  MARKETPLACE_COMMIT,
  PINNED_SCRIPT_SHA256,
  assertOwnedDir,
  assertSafeAncestors,
  verifyMarketplaceCheckout,
} from "../.github/marketplace/check-local.mjs"

const helperSource = readFileSync(new URL("../secure_io.py", import.meta.url), "utf8")
const serviceSource = readFileSync(new URL("../Service.qml", import.meta.url), "utf8")

const behavioral = spawnSync("/usr/bin/python3", ["-I", "-S", new URL("./security-helper.py", import.meta.url).pathname], {
  encoding: "utf8",
  env: { LANG: "C.UTF-8", LC_ALL: "C.UTF-8" }
})
assert.equal(behavioral.status, 0, behavioral.stderr || behavioral.stdout)

// Producer and cache limits are explicit and enforced while streaming, not
// inferred solely from Content-Length.
assert.match(helperSource, /FETCH_HARD_MAX_BYTES\s*=\s*8\s*\*\s*1024\s*\*\s*1024/)
assert.match(helperSource, /CREST_MAX_BYTES\s*=\s*512\s*\*\s*1024/)
assert.match(helperSource, /Content-Length.*exceeds byte limit/)
assert.match(helperSource, /response exceeded byte limit/)
assert.match(helperSource, /FETCH_BATCH_MAX_REQUESTS/)
assert.match(helperSource, /FETCH_BATCH_HARD_MAX_BYTES/)
assert.match(helperSource, /def parse_batch_requests\(/)
assert.match(helperSource, /def run_batch\(/)
assert.match(helperSource, /allowed_hosts=DATA_HOSTS/, "batch fetch must stay on provider-data hosts")

// Writable roots come from the authenticated OS account, not HOME or another
// inherited environment variable.
assert.match(helperSource, /pwd\.getpwuid\(os\.geteuid\(\)\)/)
assert.doesNotMatch(helperSource, /os\.environ\[["']HOME["']\]|os\.environ\.get\(["']HOME["']/)

// Cached images are structurally validated, content-addressed in metadata,
// and atomically published descriptor-relative with no-follow opens.
assert.match(helperSource, /zlib\.crc32/)
assert.match(helperSource, /hashlib\.sha256/)
assert.match(helperSource, /os\.O_NOFOLLOW/)
assert.match(helperSource, /os\.replace\(temp, name, src_dir_fd=dir_fd, dst_dir_fd=dir_fd\)/)
assert.match(serviceSource, /crest-batch/)

for (const fixture of [
  "fotmob-team-9825.html",
  "fotmob-league-47.html",
  "espn-nba-scoreboard.json"
]) {
  // Compare the decompressed payload against the provider cap, not the
  // repository's gzip on-disk size.
  const bytes = fixtureBytes(fixture).byteLength
  assert.ok(bytes < 4 * 1024 * 1024, `${fixture} exceeds the configured provider cap`)
}

assert.ok(existsSync(new URL("../SecureProcess.qml", import.meta.url)))

// Local marketplace validator must never import from shared temporary
// directories and must pin an immutable revision plus script SHA-256 hashes.
const localValidatorSource = readFileSync(new URL("../.github/marketplace/check-local.mjs", import.meta.url), "utf8")
assert.doesNotMatch(localValidatorSource, /["']\/tmp\//)
assert.doesNotMatch(localValidatorSource, /\btmpdir\s*\(/)
assert.match(MARKETPLACE_COMMIT, /^[a-f0-9]{40}$/)
assert.ok(Object.keys(PINNED_SCRIPT_SHA256).length >= 10)

if (typeof process.getuid === "function") {
  const uid = process.getuid()
  assert.throws(
    () => assertSafeAncestors("/tmp/omarchy-marketplace-check", uid),
    /group\/world-writable/,
    "local validator must reject shared temporary directories such as /tmp",
  )

  const repoRoot = fileURLToPath(new URL("../", import.meta.url))
  let sandboxBase = repoRoot
  try {
    assertSafeAncestors(join(repoRoot, "probe"), uid)
  } catch {
    sandboxBase = userInfo().homedir
  }
  const sandbox = mkdtempSync(join(sandboxBase, ".security-validator-test-"))
  try {
    chmodSync(sandbox, 0o700)
    assertOwnedDir(sandbox, uid, { requirePrivate: true })

    const wideDir = join(sandbox, "wide")
    mkdirSync(wideDir, { mode: 0o755 })
    chmodSync(wideDir, 0o755)
    assert.throws(
      () => assertOwnedDir(wideDir, uid, { requirePrivate: true }),
      /non-private/,
      "private cache directories must enforce 0700 permissions",
    )

    const linkDir = join(sandbox, "link")
    symlinkSync(wideDir, linkDir)
    assert.throws(
      () => assertOwnedDir(linkDir, uid, { requirePrivate: false }),
      /non-symlink/,
      "validator must reject symlinked checkout directories",
    )

    // Unpinned/tampered git repo under a private directory must fail verification.
    const fakeRepo = join(sandbox, "fake-marketplace")
    mkdirSync(join(fakeRepo, "scripts"), { recursive: true, mode: 0o700 })
    spawnSync("git", ["init", "-q", fakeRepo], { encoding: "utf8" })
    chmodSync(fakeRepo, 0o700)
    chmodSync(join(fakeRepo, "scripts"), 0o700)
    writeFileSync(join(fakeRepo, "scripts", "security-baseline-scanner.mjs"), "export {};\n")
    spawnSync("git", ["-C", fakeRepo, "add", "scripts/security-baseline-scanner.mjs"], { encoding: "utf8" })
    spawnSync(
      "git",
      ["-C", fakeRepo, "-c", "user.name=Test", "-c", "user.email=test@example.com", "commit", "-q", "-m", "fake"],
      { encoding: "utf8" },
    )

    chmodSync(join(fakeRepo, ".git"), 0o770)
    assert.throws(
      () => verifyMarketplaceCheckout(fakeRepo, uid, { requirePrivate: false }),
      /untrusted \.git/,
      "validator must reject group/world-writable .git directories",
    )

    chmodSync(join(fakeRepo, ".git"), 0o700)
    assert.throws(
      () => verifyMarketplaceCheckout(fakeRepo, uid, { requirePrivate: false }),
      /revision mismatch/,
      "validator must reject unpinned marketplace checkouts",
    )
  } finally {
    rmSync(sandbox, { recursive: true, force: true })
  }
}

// Bundled third-party flag-icons SVGs must include the full upstream MIT notice.
const noticesText = readFileSync(new URL("../THIRD_PARTY_NOTICES.md", import.meta.url), "utf8")
const flagLicenseText = readFileSync(new URL("../assets/flags/LICENSE", import.meta.url), "utf8")
for (const [label, text] of [["THIRD_PARTY_NOTICES.md", noticesText], ["assets/flags/LICENSE", flagLicenseText]]) {
  assert.match(text, /Copyright \(c\) 2013 Panayiotis Lipiridis/, `${label} missing upstream copyright`)
  assert.match(text, /Permission is hereby granted, free of charge/, `${label} missing MIT permission notice`)
  assert.match(text, /THE SOFTWARE IS PROVIDED "AS IS"/, `${label} missing MIT warranty disclaimer`)
}

console.log("Security hardening suite passed (caps, canonical home, no-follow state/cache, atomic image validation, pinned local validator, MIT notices)")
