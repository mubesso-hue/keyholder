// Checks, in a few seconds and before a Mac is involved, that an upload to
// TestFlight can work: the App Store Connect key is present, Apple accepts it,
// and the app exists there. Run by .github/workflows/testflight.yml.
//
// Reads ASC_KEY_ID, ASC_ISSUER_ID, ASC_KEY_P8 and BUNDLE_ID from the environment.
// Exits 1 with a plain explanation when the upload could not succeed.

const crypto = require("crypto");

const API = "https://api.appstoreconnect.apple.com";

function fail(message) {
  // One line, so GitHub shows it whole on the run's summary page.
  console.log(`::error::${message.replace(/\s*\n\s*/g, " ")}`);
  process.exitCode = 1;
}

function warn(message) {
  console.log(`::warning::${message.replace(/\s*\n\s*/g, " ")}`);
}

/// The names of the settings that are empty.
function missing(env) {
  return ["ASC_KEY_ID", "ASC_ISSUER_ID", "ASC_KEY_P8"].filter((name) => !(env[name] || "").trim());
}

/// A short-lived token for the App Store Connect API, signed with the key file.
function token(env, now = Math.floor(Date.now() / 1000)) {
  const part = (value) => Buffer.from(JSON.stringify(value)).toString("base64url");
  const head = part({ alg: "ES256", kid: env.ASC_KEY_ID.trim(), typ: "JWT" });
  const body = part({ iss: env.ASC_ISSUER_ID.trim(), iat: now, exp: now + 600, aud: "appstoreconnect-v1" });
  const signature = crypto.sign("sha256", Buffer.from(`${head}.${body}`), {
    key: env.ASC_KEY_P8,
    dsaEncoding: "ieee-p1363",
  });
  return `${head}.${body}.${signature.toString("base64url")}`;
}

async function check(env, request = fetch) {
  const empty = missing(env);
  if (empty.length > 0) {
    fail(`Nothing was uploaded: the repository has no ${empty.join(", ")}.
      Create a team key with Admin access in App Store Connect (Users and Access, Integrations,
      App Store Connect API) and add these under Settings, Secrets and variables, Actions.`);
    return;
  }

  let jwt;
  try {
    jwt = token(env);
  } catch (error) {
    fail(`ASC_KEY_P8 is not a usable key file (${error.message}). Paste the whole AuthKey_XXXX.p8 file,
      from -----BEGIN PRIVATE KEY----- to -----END PRIVATE KEY-----, line breaks included.`);
    return;
  }

  const bundle = (env.BUNDLE_ID || "").trim();
  let response;
  try {
    const query = `filter[bundleId]=${encodeURIComponent(bundle)}&fields[apps]=name,bundleId`;
    response = await request(`${API}/v1/apps?${query}`, { headers: { Authorization: `Bearer ${jwt}` } });
  } catch (error) {
    warn(`Could not reach App Store Connect to check the key (${error.message}). Carrying on.`);
    return;
  }

  if (response.status === 401) {
    fail(`App Store Connect does not accept the key (401). Check that ASC_KEY_ID and ASC_ISSUER_ID
      are copied exactly, that ASC_KEY_P8 is the file of that same key, and that the key has not been revoked.`);
    return;
  }
  if (response.status === 403) {
    fail(`The key is not allowed to see the team's apps (403). It needs Admin access.`);
    return;
  }
  if (!response.ok) {
    warn(`App Store Connect answered ${response.status} when asked about the app. Carrying on.`);
    return;
  }

  const apps = ((await response.json()).data || []).filter((app) => app.attributes && app.attributes.bundleId === bundle);
  if (apps.length === 0) {
    fail(`App Store Connect has no app with the bundle id ${bundle} that this key can see.
      Create it there first (Apps, the + button, New App), then run this again.`);
    return;
  }
  console.log(`The key works and the app is there: ${apps[0].attributes.name} (${bundle}).`);
}

module.exports = { check, missing, token };

if (require.main === module) {
  check(process.env);
}
