import { access } from "node:fs/promises";
import { constants } from "node:fs";
import { spawn } from "node:child_process";
import path from "node:path";
import { fileURLToPath } from "node:url";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const repoRoot = path.resolve(__dirname, "..");
const iosDir = path.join(repoRoot, "ios");

async function exists(targetPath) {
  try {
    await access(targetPath, constants.F_OK);
    return true;
  } catch {
    return false;
  }
}

function runCap(args) {
  return new Promise((resolve, reject) => {
    const child = spawn("npx", ["cap", ...args], {
      cwd: repoRoot,
      stdio: "inherit",
      shell: true,
    });
    child.on("exit", (code) => {
      if (code === 0) resolve();
      else reject(new Error(`npx cap ${args.join(" ")} exited with code ${code}`));
    });
    child.on("error", reject);
  });
}

if (await exists(iosDir)) {
  console.log("iOS project already exists; syncing instead of re-adding it.");
  await runCap(["sync", "ios"]);
} else {
  await runCap(["add", "ios"]);
}
