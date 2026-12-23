## Small shared helpers ported from the old statusbar util:
## process/file IO without std/re (the bar must start even when
## PCRE1 cannot be dlopened).

import std/[os, osproc, strutils]
import std/unicode except splitWhitespace

proc readOrEmpty*(path: string): string =
  try: readFile(path) except CatchableError: ""

proc sh*(cmd: string, args: varargs[string]): string =
  ## Run a command (argv verbatim), return stdout stripped;
  ## empty string on any failure.
  let exe = findExe(cmd)
  if exe.len == 0: return ""
  try:
    result = execProcess(exe, args = args, options = {}).strip()
  except CatchableError:
    result = ""

proc spawnDetached*(cmd: string) =
  ## Fire-and-forget through sh -c with stdio nowhere.
  try:
    let p = startProcess(findExe("sh"),
      args = ["-c", cmd & " >/dev/null 2>&1 & disown"], options = {})
    p.close()
  except CatchableError:
    discard

proc isUnsignedInt*(s: string): bool =
  if s.len == 0: return false
  for c in s:
    if c < '0' or c > '9': return false
  true

proc csvIntPair*(s: string): (string, string) =
  ## First line whose first two comma fields are unsigned ints
  ## (nvidia-smi csv row "57, 43" -> ("57", "43")).
  for line in s.splitLines:
    let cols = line.split(',')
    if cols.len >= 2:
      let (a, b) = (cols[0].strip, cols[1].strip)
      if isUnsignedInt(a) and isUnsignedInt(b): return (a, b)
  ("", "")

proc percentValue*(s: string): string =
  ## First "NN%" run in s ("45"), "" when absent.
  var i = 0
  while i < s.len:
    if s[i] in '0' .. '9':
      var j = i
      while j < s.len and s[j] in '0' .. '9':
        inc j
      if j < s.len and s[j] == '%':
        return s[i ..< j]
      i = j
    else:
      inc i
  ""

proc truncateRunes*(s: string, n: int): string =
  let rs = toRunes(s)
  if rs.len > n: $(rs[0 .. n - 4]) & "..." else: s

proc findWindow*(appId: string): bool =
  ## True when a window with this app_id exists (sway tree grep).
  let tree = sh("swaymsg", "-t", "get_tree")
  tree.contains("\"app_id\":\"" & appId & "\"") or
    tree.contains("\"app_id\": \"" & appId & "\"")
