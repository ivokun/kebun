// Adds a short digest of curated memory to every session, so that recall does
// not depend on the model deciding to search. The daemon builds and bounds the
// digest; this plugin only picks the scopes. It is fetched once per session and
// then reused verbatim: a changing system prompt would defeat prompt caching.
// Memory is an aid: any failure means no digest, never a failed request.
import http from "node:http"
import os from "node:os"
import path from "node:path"

const TIMEOUT_MS = 1500
const MAX_SESSIONS = 500
const MAX_QUERY = 4000

const slug = (value) => value.toLowerCase().replace(/[^a-z0-9._-]+/g, "-").replace(/^[^a-z0-9]+/, "").slice(0, 100)

// The canonical checkout keeps one scope across all worktrees of a project.
const scopesFor = (directory) => {
  const scopes = []
  const project = slug(path.basename(directory ?? ""))
  if (project && directory !== os.homedir()) scopes.push(`project:${project}`)
  const user = slug(os.userInfo().username)
  if (user) scopes.push(`user:${user}`)
  return scopes
}

const firstPrompt = (messages) => {
  const content = messages?.find((message) => message.role === "user")?.content
  if (typeof content === "string") return content.slice(0, MAX_QUERY)
  if (!Array.isArray(content)) return ""
  return content
    .filter((part) => part.type === "text" && typeof part.text === "string")
    .map((part) => part.text)
    .join("\n")
    .slice(0, MAX_QUERY)
}

const recall = (socketPath, request) =>
  new Promise((resolve) => {
    const body = JSON.stringify(request)
    const outgoing = http.request(
      {
        socketPath,
        method: "POST",
        path: "/v1/recall",
        headers: { "content-type": "application/json", "content-length": Buffer.byteLength(body) },
        signal: AbortSignal.timeout(TIMEOUT_MS),
      },
      (incoming) => {
        let raw = ""
        incoming.setEncoding("utf8")
        incoming.on("data", (chunk) => (raw += chunk))
        incoming.on("error", () => resolve(""))
        incoming.on("end", () => {
          try {
            const text = incoming.statusCode === 200 ? JSON.parse(raw).text : ""
            resolve(typeof text === "string" ? text : "")
          } catch {
            resolve("")
          }
        })
      },
    )
    outgoing.on("error", () => resolve(""))
    outgoing.end(body)
  })

export default {
  id: "memory-recall",

  async setup(ctx) {
    const runtimeDir = process.env.XDG_RUNTIME_DIR
    if (!runtimeDir) return
    const socketPath = path.join(runtimeDir, "kebun-memory", "memory.sock")
    const scopes = scopesFor(ctx.location?.project?.canonical ?? ctx.location?.directory)
    if (scopes.length === 0) return
    const digests = new Map()

    await ctx.session.hook("context", async (event) => {
      let digest = digests.get(event.sessionID)
      if (!digest) {
        digest = recall(socketPath, { scopes, query: firstPrompt(event.messages) }).catch(() => "")
        digests.set(event.sessionID, digest)
        if (digests.size > MAX_SESSIONS) digests.delete(digests.keys().next().value)
      }
      const text = await digest
      if (text) event.system.push({ type: "text", text })
    })
  },
}
