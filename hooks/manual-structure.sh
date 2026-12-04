# shellcheck shell=bash
# manual-structure.sh — find hand-made Foundry app structure in shell commands.
#
# Sourced by hooks/foundry-cli-guard.sh and test-skill.sh. manual_structure
# reads shell commands on stdin and prints "mkdir" when one creates an app
# directory (api-integrations/, functions/, ui/, and so on) at the app root,
# and "manifest" when one writes manifest.yml, each at most once. Heredoc bodies
# are removed, with the opener line kept so a redirect on it (`cat <<'EOF' >
# manifest.yml`) still counts. A quoted string that is a whole word is unquoted
# so `mkdir -p "functions"` matches, and any other quoted text is masked, so a
# mention inside a commit message or `python3 -c '...'` doesn't count.

manual_structure() {
  jq -Rrs "$(cat <<'JQ'
def app_dir: "(api-integrations|workflows|functions|collections|ui|agents|knowledge-bases|knowledge_bases)";
# manifest.yml as a path's last part, in this directory or an app directory below it
def manifest: "(?:[^[:space:]/]*/)*manifest\\.yml";
gsub("(?<opener><<-?[[:space:]]*[\"']?(?<w>[A-Za-z_][A-Za-z0-9_]*)[\"']?[^\n]*)\n(?:[^\n]*\n)*?[[:space:]]*\\k<w>(?=[[:space:]]|\\)|$)"; .opener)
| gsub("(?<pre>^|[[:space:]=/])\"(?<q>[A-Za-z0-9_./-]+)\"(?=$|[[:space:];&|)])"; .pre + .q)
| gsub("(?<pre>^|[[:space:]=/])'(?<q>[A-Za-z0-9_./-]+)'(?=$|[[:space:];&|)])"; .pre + .q)
| gsub("\"(?:\\\\.|[^\"\\\\])*\""; "\"\"")
| gsub("'[^']*'"; "''")
| gsub("\\\\\n"; " ")
| [splits("[\n;&|()\\x60]+")
   | sub("^[[:space:]]*(?:[A-Za-z_][A-Za-z0-9_]*=[^[:space:]]*[[:space:]]+)*"; "")
   | if test("^(?:sudo[[:space:]]+)?mkdir[[:space:]]")
          and test("[[:space:]](?:\\./)?" + app_dir + "(?:/[^[:space:]]*)?(?:[[:space:]]|$)")
     then "mkdir"
     elif test(">>?[[:space:]]*" + manifest + "(?:[[:space:]]|$)")
          or test("^(?:cp|mv)[[:space:]](?:.*[[:space:]])?" + manifest + "[[:space:]]*$")
          or test("^(?:tee|touch)[[:space:]](?:[^[:space:]]+[[:space:]]+)*" + manifest + "(?:[[:space:]]|$)")
     then "manifest"
     else empty end]
| unique | .[]
JQ
)"
}
