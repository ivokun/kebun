import { MemoryError } from "./errors.js";

// High-precision credential shapes only. This is a backstop for the curation
// policy, not a guarantee: an unrecognized secret still passes.
const patterns: readonly RegExp[] = [
  /-----BEGIN [A-Z ]*PRIVATE KEY-----/,
  /AGE-SECRET-KEY-1[0-9A-Z]{50,}/,
  /\bgh[pousr]_[A-Za-z0-9]{30,}/,
  /\bgithub_pat_[A-Za-z0-9_]{30,}/,
  /\bglpat-[A-Za-z0-9_-]{20,}/,
  /\bnpm_[A-Za-z0-9]{30,}/,
  /\bhf_[A-Za-z0-9]{30,}/,
  /\b(?:AKIA|ASIA)[0-9A-Z]{16}\b/,
  /\bAIza[0-9A-Za-z_-]{35}/,
  /\bxox[abeprs]-[A-Za-z0-9-]{20,}/,
  /\b(?:sk|rk)_live_[A-Za-z0-9]{16,}/,
  /(?<![A-Za-z0-9_-])sk-(?=[A-Za-z0-9_-]*[0-9])(?=[A-Za-z0-9_-]*[A-Z])[A-Za-z0-9_-]{24,}/,
  /\btskey-[a-z]+-[A-Za-z0-9]+-[A-Za-z0-9]{16,}/,
  /\beyJ[A-Za-z0-9_-]{10,}\.eyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}/,
  // user:password@host URLs, excluding <placeholders>, ${vars} and ***.
  /[a-z][a-z0-9+.-]*:\/\/[^\s/:@]*:(?![<${*[])[^\s/@]{3,}@/i,
  /\bbearer\s+(?=[A-Za-z0-9._~+/-]*[0-9])(?=[A-Za-z0-9._~+/-]*[A-Za-z])[A-Za-z0-9._~+/-]{24,}/i,
  // secret-named assignment of a mixed, random-looking value.
  /(?:password|passwd|secret|token|api[_-]?key)["']?\s*[:=]\s*["']?(?=[A-Za-z0-9+_=-]*[0-9])(?=[A-Za-z0-9+_=-]*[a-z])(?=[A-Za-z0-9+_=-]*[A-Z])[A-Za-z0-9+_=-]{20,}/,
];

/** The rejection never echoes the value, or which field contained it. */
export function rejectSecrets(value: unknown): void {
  if (typeof value === "string") {
    if (patterns.some((pattern) => pattern.test(value))) {
      throw new MemoryError("secret_detected", 422, "Text looks like it contains a credential; remove it and retry.");
    }
  } else if (Array.isArray(value)) {
    for (const item of value) rejectSecrets(item);
  } else if (typeof value === "object" && value !== null) {
    for (const item of Object.values(value)) rejectSecrets(item);
  }
}
