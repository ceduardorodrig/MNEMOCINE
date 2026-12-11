#!/usr/bin/env bash
# lesson-harvest.sh — harvests the `LESSON:` lines from subagent transcripts of
# the last 24 h, deduplicates them against the backlog and the skills, and writes
# a triage report. It does NOT write to the backlog or to a skill: report only.
#
# Usage:
#   mnemocine/scripts/lesson-harvest.sh
#   WINDOW_HOURS=48 mnemocine/scripts/lesson-harvest.sh
#   mnemocine/scripts/lesson-harvest.sh -h|--help   print this header
#
# Output: ~/.hermes/cache/lessons/pending-YYYYMMDD.md (overwrites within the same day).
#
# ---------------------------------------------------------------------------
# REAL FORMAT DISCOVERED ON 2026-12-04 (fd + bat + sqlite3 + jq)
# ---------------------------------------------------------------------------
# 1) Live transcript: ~/.hermes/cache/delegation/live/deleg_<8hex>/
#    - manifest.json:
#        {"delegation_id":"deleg_…","started":"YYYY-MM-DD HH:MM:SS",
#         "completed":"…","tasks":[{"index":0,"goal":"…","log":"…/task-0.log",
#         "status":"completed","exit_reason":"completed"}]}
#    - task-<N>.log: a header of 7 lines and, after it, lines such as
#        "HH:MM:SS <role>| <content>"
#      with role in {user,start,think,assistant,tool,result,final}.
#      The child's final report is ONE `assistant|` line (the transcript flattens
#      the markdown), so `LESSON:` does NOT start the line: it comes at the end,
#      after ". " (or `— `). The writer also TRUNCATES long lines as "…(+N chars)".
# 2) state.db (~/.hermes/state.db, sqlite3 -readonly):
#    - messages(session_id, role, content, timestamp) stores the text WITHOUT
#      truncation (the live log is what truncates);
#    - sessions(source='subagent') identifies the child sessions;
#    - async_delegations.result_json.results[].summary carries the
#      COMPLETE final report, with delegation_id and task_index — the best source.
# 3) Marker variants seen in the corpus: "LESSON: …" and "**LESSON:** …".
#    A mention inside backticks (e.g. "the `LESSON:` token") is NOT a lesson; that is why
#    the extractor requires a line start or a sentence boundary and rejects the backtick.
# ---------------------------------------------------------------------------
set -euo pipefail

VAULT="${VAULT:-/mnt/NVME_PCI/agentic-ai}"
LIVE_DIR="${LIVE_DIR:-$HOME/.hermes/cache/delegation/live}"
STATE_DB="${STATE_DB:-$HOME/.hermes/state.db}"
SKILLS="${SKILLS:-$HOME/.hermes/skills}"
OUT_DIR="${OUT_DIR:-$HOME/.hermes/cache/lessons}"
WINDOW_HOURS="${WINDOW_HOURS:-24}"
CATALOGUE="${CATALOGUE:-$VAULT/mnemocine/scripts/locale/pt_BR.json}"

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
  awk 'NR > 1 && /^set -euo pipefail/ { exit } NR > 1 { sub(/^# ?/, ""); print }' "$0"
  exit 0
fi

NOW=$(date +%s)
CUTOFF=$(( NOW - WINDOW_HOURS * 3600 ))
TODAY=$(date +%Y%m%d)
OUT="$OUT_DIR/pending-$TODAY.md"
WORK=$(mktemp -d "${TMPDIR:-/tmp}/lesson-harvest.XXXXXX")
trap 'rm -rf "$WORK"' EXIT

mkdir -p "$OUT_DIR"
: > "$WORK/raw.jsonl"
: > "$WORK/snapshots.tsv"
# Where the stderr of an optional stage goes instead of /dev/null. A harvester that
# reports "0 lessons" because sqlite3 failed is the GB-148 mute: the failure is kept
# here and echoed as a warning, while the report is still produced.
ERR_LOG="$WORK/errors.log"
: > "$ERR_LOG"

warn() { echo "lesson-harvest: $*" >&2; }

have() { command -v "$1" >/dev/null 2>&1; }

[[ -r "$CATALOGUE" ]] || { echo "missing report catalogue: $CATALOGUE" >&2; exit 1; }

# Splits text on 0x1f (unit separator) when converting TSV to JSON.
to_jsonl() {
  # $1 = TSV file with: id \x1f origin \x1f trunc \x1f text
  jq -R -c 'split("\u001f")
            | select(length >= 4 and (.[3] | length) > 0)
            | {id:.[0], origins:[.[1]], trunc:(.[2] == "1"), text:.[3]}' "$1"
}

# ---------------------------------------------------------------------------
# 1. Lessons from the session store (result_json — full text)
# ---------------------------------------------------------------------------
collect_from_delegations() {
  [[ -r "$STATE_DB" ]] || return 0
  have sqlite3 || return 0
  local out="$WORK/deleg.tsv"
  : > "$out"
  sqlite3 -readonly -json "$STATE_DB" "
      SELECT delegation_id, result_json
      FROM async_delegations
      WHERE dispatched_at >= $CUTOFF AND result_json IS NOT NULL;" 2>>"$ERR_LOG" \
  | jq -r '
      .[]?
      | .delegation_id as $d
      | (.result_json | fromjson? | .results[]?)
      | select(.summary)
      | .task_index as $i
      | .summary as $s
      | ([ $s | split("\n")[]
           | select(test("(?i)^[ \\t]*(\\*\\*)?LESSON:(\\*\\*)?[ \\t]+\\S"))
           | sub("(?i)^[ \\t]*(\\*\\*)?LESSON:(\\*\\*)?[ \\t]+";"") ]) as $a
      | ([ $s | split("\n")[]
           | select(test("(?i)[.!?][ \\t]+(\\*\\*)?LESSON:(\\*\\*)?[ \\t]+\\S"))
           | sub("(?i)^.*[.!?][ \\t]+(\\*\\*)?LESSON:(\\*\\*)?[ \\t]+";"") ]) as $b
      | (($a + $b) | unique)[]
      | [$d + "#" + ($i|tostring), $d + "/task-" + ($i|tostring), "0", .]
      | @tsv' 2>>"$ERR_LOG" \
  | awk -F'\t' 'NF>=4 {gsub(/\t/," ",$4); print $1 "\037" $2 "\037" $3 "\037" $4}' > "$out" \
    || warn "delegation harvest failed — see ${ERR_LOG}"
  [[ -s "$out" ]] && to_jsonl "$out" >> "$WORK/raw.jsonl"
  return 0
}

# ---------------------------------------------------------------------------
# 2. Lessons from the live transcripts (text possibly truncated)
# ---------------------------------------------------------------------------
collect_from_live() {
  [[ -d "$LIVE_DIR" ]] || return 0
  local out="$WORK/live.tsv"
  : > "$out"
  local m d deleg started started_epoch log
  for m in "$LIVE_DIR"/deleg_*/manifest.json; do
    [[ -f "$m" ]] || continue
    started=$(jq -r '.started // empty' "$m" 2>/dev/null || true)
    if [[ -n "$started" ]] && started_epoch=$(date -d "$started" +%s 2>/dev/null); then
      (( started_epoch >= CUTOFF )) || continue
    else
      started_epoch=$(date -r "$m" +%s 2>/dev/null || echo 0)
      (( started_epoch >= CUTOFF )) || continue
    fi
    d=$(dirname "$m")
    deleg=$(jq -r '.delegation_id // empty' "$m" 2>/dev/null || true)
    [[ -n "$deleg" ]] || deleg=$(basename "$d")
    for log in "$d"/task-*.log; do
      [[ -f "$log" ]] || continue
      awk -v deleg="$deleg" -v logf="$log" '
        /^[0-9][0-9]:[0-9][0-9]:[0-9][0-9][ \t]+(assistant|final)[ \t]*\|/ {
          line=$0
          sub(/^[0-9][0-9]:[0-9][0-9]:[0-9][0-9][ \t]+(assistant|final)[ \t]*\|[ \t]*/, "", line)
          if      (match(line, /^(\*\*)?LESSON:(\*\*)?[ \t]+/))          s=substr(line, RLENGTH+1)
          else if (match(line, /[.!?][ \t]+(\*\*)?LESSON:(\*\*)?[ \t]+/)) s=substr(line, RSTART+RLENGTH)
          else next
          gsub(/\t/, " ", s)
          print deleg "\t" logf "\t" s
        }' "$log" >> "$out" || true
    done
  done
  # Marks truncation and converts to JSONL.
  if [[ -s "$out" ]]; then
    awk -F'\t' 'NF>=3 {
        s=$3; t=0
        if (sub(/[ \t]*…\(\+[0-9]+ chars\)[ \t]*$/, "", s)) t=1
        gsub(/\t/, " ", s)
        print $1 "\037" $2 "\037" t "\037" s
      }' "$out" > "$WORK/live.final.tsv"
    to_jsonl "$WORK/live.final.tsv" >> "$WORK/raw.jsonl"
  fi
  return 0
}

# ---------------------------------------------------------------------------
# 3. Lessons from subagent messages in state.db (full text)
# ---------------------------------------------------------------------------
collect_from_db() {
  [[ -r "$STATE_DB" ]] || return 0
  have sqlite3 || return 0
  local out="$WORK/db.tsv"
  : > "$out"
  sqlite3 -readonly -json "$STATE_DB" "
      SELECT m.session_id AS sid, m.content AS content
      FROM messages m JOIN sessions s ON s.id = m.session_id
      WHERE m.role = 'assistant'
        AND m.timestamp >= $CUTOFF
        AND m.content LIKE '%LESSON:%'
        AND (s.source = 'subagent'
             OR json_extract(CASE WHEN json_valid(s.model_config)
                                  THEN s.model_config ELSE '{}' END,
                             '\$._delegate_from') IS NOT NULL);" 2>>"$ERR_LOG" \
  | jq -r '
      .[]?
      | .sid as $sid
      | (.content | split("\n")[])
      | select(test("(?i)^[ \\t]*(\\*\\*)?LESSON:(\\*\\*)?[ \\t]+\\S")
               or test("(?i)[.!?][ \\t]+(\\*\\*)?LESSON:(\\*\\*)?[ \\t]+\\S"))
      | sub("(?i)^.*LESSON:(\\*\\*)?[ \\t]+";"")
      | [$sid, ("state.db:" + $sid), "0", .]
      | @tsv' 2>>"$ERR_LOG" \
  | awk -F'\t' 'NF>=4 {gsub(/\t/," ",$4); print $1 "\037" $2 "\037" $3 "\037" $4}' > "$WORK/db.final.tsv" \
    || warn "state.db harvest failed — see ${ERR_LOG}"
  [[ -s "$WORK/db.final.tsv" ]] && to_jsonl "$WORK/db.final.tsv" >> "$WORK/raw.jsonl"
  return 0
}

# ---------------------------------------------------------------------------
# 4. Deduplication units: backlog lines + SKILL.md lines
#    Snapshot first: the backlog changes while it is being read (lesson of 2026-12-04).
# ---------------------------------------------------------------------------
build_units() {
  : > "$WORK/bl.tsv"
  local f snap sha lines
  for f in governance/backlog.md mnemocine/backlog.md; do
    [[ -r "$VAULT/$f" ]] || continue
    snap="$WORK/$(basename "$f").snap"
    cp "$VAULT/$f" "$snap"
    sha=$(sha256sum "$snap" | awk '{print $1}')
    lines=$(wc -l < "$snap")
    printf '%s\t%s\t%s\n' "$f" "$sha" "$lines" >> "$WORK/snapshots.tsv"
    awk -v F="$VAULT/$f" '/^\| \*\*(GB|HB)-/ {printf "%s\037%d\037%s\n", F, FNR, $0}' "$snap" >> "$WORK/bl.tsv"
  done
  jq -R -c 'split("\u001f") | select(length>=3) | {loc:(.[0]+":"+.[1]), text:.[2]}' \
    "$WORK/bl.tsv" > "$WORK/bl.jsonl" 2>>"$ERR_LOG" \
    || warn "backlog index failed — dedupe will miss every GB/HB row"

  : > "$WORK/sk.jsonl"
  local list
  if have fd; then
    list=$(fd -t f '^SKILL\.md$' "$SKILLS" 2>>"$ERR_LOG") \
      || warn "cannot list SKILL.md under ${SKILLS} — every lesson will look new"
  else
    list=$(find "$SKILLS" -type f -name SKILL.md 2>>"$ERR_LOG") \
      || warn "cannot list SKILL.md under ${SKILLS} — every lesson will look new"
  fi
  while IFS= read -r f; do
    [[ -n "$f" && -r "$f" ]] || continue
    awk -v F="$f" 'NF {printf "%s\037%d\037%s\n", F, FNR, $0}' "$f" \
      | jq -R -c 'split("\u001f") | select(length>=3) | {loc:(.[0]+"#"+.[1]), text:.[2]}' \
      >> "$WORK/sk.jsonl" 2>/dev/null || true
  done <<< "$list"

  cat "$WORK/bl.jsonl" "$WORK/sk.jsonl" | jq -s -c '.' > "$WORK/units.json" 2>>"$ERR_LOG" \
    || { warn "unit index failed — dedupe is blind this run"; echo '[]' > "$WORK/units.json"; }
}

# ---------------------------------------------------------------------------
# 5. Merge of repeated lessons (truncated log + full result_json)
# ---------------------------------------------------------------------------
merge_lessons() {
  if [[ -s "$WORK/raw.jsonl" ]]; then
    jq -s -c '
      def normkey: ascii_downcase | gsub("[^a-z0-9]+";"") | .[0:60];
      map(. + {k:(.text|normkey)})
      | group_by(.k)
      | map(sort_by(-(.text|length)) as $g
            | {id:$g[0].id,
               text:$g[0].text,
               origins:([$g[].origins[]] | unique),
               trunc:([$g[].trunc] | all)})
      | sort_by(.id)
    ' "$WORK/raw.jsonl" > "$WORK/lessons.json" 2>>"$ERR_LOG" \
      || { warn "lesson merge failed — the report would claim zero lessons"; echo '[]' > "$WORK/lessons.json"; }
  else
    echo '[]' > "$WORK/lessons.json"
  fi
}

# ---------------------------------------------------------------------------
# 6. Dedupe (4+ words in common, case-insensitive) + destination (§9.4)
# ---------------------------------------------------------------------------
enrich() {
  local stop='["para","como","quando","onde","porque","isso","este","esta","esse","essa","aquele","aquela","mais","menos","muito","pode","deve","fazer","feito","seja","sera","pelo","pela","pelos","pelas","entre","sobre","depois","antes","tambem","apenas","cada","todo","toda","todos","todas","outro","outra","mesmo","mesma","nao","uma","dos","das","por","que","com","sem","sao","foi","ser","ter","seu","sua","seus","suas","the","and","that","with","this","from","have","will","when","where","what","which","your","their","there","than","then","into","only","also","must","should","would","could","does","done","been","not","but","for","its"]'
  jq -n --slurpfile L "$WORK/lessons.json" --slurpfile U "$WORK/units.json" --argjson stop "$stop" '
    def norm: ascii_downcase
      | gsub("[áàâãä]";"a") | gsub("[éèêë]";"e") | gsub("[íìîï]";"i")
      | gsub("[óòôõö]";"o") | gsub("[úùûü]";"u") | gsub("ç";"c");
    def toks: norm | [scan("[a-z0-9]{4,}")] | unique
      | map(select((. as $t | ($stop|index($t)) | not)));

    ($U[0] // [] | map(. + {tk:(.text|toks)})) as $units
    | ([ $units[] | .tk[] ] | group_by(.) | map({(.[0]): length}) | add // {}) as $df
    | ($units|length) as $nunit
    | (($nunit * 0.006) | floor | if . < 10 then 10 else . end) as $dfmax

    | ($L[0] // []) | map(. + {tk:(.text|toks)}) | map(. as $l
      | ($units | map(. as $u
          | ([$l.tk[] | select(. as $t | $u.tk|index($t))]) as $w
          | {loc:$u.loc,
             utext:$u.text,
             common:($w|length),
             dist:([$w[] | select(. as $t | ($df[$t] // 0) <= $dfmax)]|length),
             words:$w})
        | map(select(.common >= 4 and .dist >= 2))
        | sort_by(.common) | reverse | .[0]) as $best
      | (.text|ascii_downcase) as $s
      | { gb:    ([ $s | indices("stenio"), indices(" gate"), indices("regra"),
                    indices("deve "), indices("valid"), indices("check"), indices("lint"),
                    indices("test"), indices("falha"), indices("erro"), indices("bloque"),
                    indices("proib"), indices("nunca"), indices("sempre"), indices("detect"),
                    indices("alarme"), indices("alerta"), indices("sec-"), indices("arch-"),
                    indices("test-"), indices("policy"), indices("veredito") ]
                  | map(length) | add // 0),
          skill: ([ $s | indices("use "), indices("usa "), indices("usar"), indices("rode"),
                    indices("execute"), indices("comando"), indices("flag"), indices("--"),
                    indices("procedimento"), indices("passo"), indices("workflow"),
                    indices("grep"), indices("awk"), indices("ssh "), indices("git "),
                    indices("python"), indices("app_root"), indices("base64"), indices("export"),
                    indices("script"), indices("clone"), indices("pipe"), indices("leia"),
                    indices("confira"), indices("cheque"), indices("congele"), indices("ancore"),
                    indices("prefira"), indices("mapear"), indices("filtrar"), indices("consulte"),
                    indices("aceita"), indices("jq "), indices("xh "), indices("reporte"),
                    indices("snapshot") ]
                  | map(length) | add // 0),
          doc:   ([ $s | indices("não tem"), indices("nao tem"), indices("não existe"),
                    indices("nao existe"), indices("instalado"), indices("versão"),
                    indices("versao"), indices("caminho"), indices("porta"), indices("endpoint"),
                    indices(" branch"), indices("commit"), indices("localiza"), indices("diretório"),
                    indices("diretorio"), indices("host"), indices("serviço"),
                    indices("servico") ]
                  | map(length) | add // 0) } as $sc
      | (if $sc.skill >= 2 and $sc.skill >= $sc.gb then
           {dest:"skill", why:"procedure — changes what the next agent does when it touches the subject"}
         elif $sc.gb >= 2 then
           {dest:"GB", why:"the machine can detect it — becomes a rule/check in the gate"}
         elif $sc.doc >= 1 then
           {dest:"doc", why:"environment fact — document where it is read (§9.4 calls it memory; here, doc)"}
         else
           {dest:"nenhum", why:"does not change action, is not a permanent fact and is not detectable"}
         end) as $d
      | {id, text, origins, trunc,
         match:(if $best then
                  ($best | . + {ref:
                    (if (.loc|contains("/SKILL.md#"))
                     then (.loc | sub("/SKILL\\.md#.*$";"") | split("/") | .[-1])
                     else ((.utext | capture("\\*\\*(?<id>(GB|HB)-[0-9]+)\\*\\*").id) // "") end)})
                else null end),
         dest:$d.dest, why:$d.why, scores:$sc})
  ' > "$WORK/enriched.json" 2>>"$ERR_LOG" \
    || { warn "enrichment failed — see ${ERR_LOG}"; echo '[]' > "$WORK/enriched.json"; }
}

# ---------------------------------------------------------------------------
# 7. Report
# ---------------------------------------------------------------------------
write_report() {
  local n_lessons n_new n_match n_skill n_gb n_doc n_none
  n_lessons=$(jq 'length' "$WORK/enriched.json")
  n_new=$(jq '[.[] | select(.match == null)] | length' "$WORK/enriched.json")
  n_match=$(( n_lessons - n_new ))
  n_skill=$(jq '[.[] | select(.dest == "skill")] | length' "$WORK/enriched.json")
  n_gb=$(jq '[.[] | select(.dest == "GB")] | length' "$WORK/enriched.json")
  n_doc=$(jq '[.[] | select(.dest == "doc")] | length' "$WORK/enriched.json")
  n_none=$(jq '[.[] | select(.dest == "nenhum")] | length' "$WORK/enriched.json")

  jq -R -s -c 'split("\n") | map(select(length>0) | split("\t")
      | {file:.[0], sha:.[1], lines:(.[2]|tonumber)})' \
    "$WORK/snapshots.tsv" > "$WORK/snapshots.json" 2>>"$ERR_LOG" \
    || { warn "snapshot list failed — the report will not show which files were read"; echo '[]' > "$WORK/snapshots.json"; }
  local skill_lines
  skill_lines=$(wc -l < "$WORK/sk.jsonl" 2>/dev/null || echo 0)

  jq -n \
    --arg date "$(date +'%Y-%m-%d')" \
    --arg since "$(date -d "@$CUTOFF" '+%Y-%m-%d %H:%M')" \
    --arg live "$LIVE_DIR" --arg db "$STATE_DB" \
    --argjson hours "$WINDOW_HOURS" \
    --argjson n "$n_lessons" --argjson fresh "$n_new" --argjson match "$n_match" \
    --argjson skill "$n_skill" --argjson gb "$n_gb" --argjson doc "$n_doc" --argjson none "$n_none" \
    --argjson skill_lines "$skill_lines" \
    --slurpfile S "$WORK/snapshots.json" \
    '{date:$date, since:$since, live:$live, db:$db, hours:$hours,
      n:$n, fresh:$fresh, match:$match, skill:$skill, gb:$gb, doc:$doc, none:$none,
      skill_lines:$skill_lines, snapshots:$S[0]}' > "$WORK/meta.json"

  jq -rn --slurpfile T "$CATALOGUE" --slurpfile E "$WORK/enriched.json" --slurpfile M "$WORK/meta.json" '
    def fill($s; $kv):
      reduce ($kv|to_entries[]) as $x ($s; gsub("\\{" + $x.key + "\\}"; ($x.value|tostring)));
    $T[0] as $t | $M[0] as $m | $E[0] as $e
    | "# \($t.title) — \($m.date)\n\n"
      + "> " + fill($t.window; {h:$m.hours, since:$m.since}) + "\n"
      + "> " + fill($t.sources; {live:$m.live, db:$m.db}) + "\n"
      + "> " + $t.readonly + "\n\n"
      + (if ($m.snapshots|length) > 0 then
           "> " + $t.snapshot_header + "\n"
           + ([$m.snapshots[] | "> " + fill($t.snapshot_item; {file:.file, sha:(.sha[0:12]), lines:.lines})] | join("\n")) + "\n"
           + "> " + fill($t.skills_indexed; {n:$m.skill_lines}) + "\n\n"
         else "" end)
      + "## \($t.summary_header)\n\n"
      + fill($t.summary; {n:$m.n, new:$m.fresh, match:$m.match}) + "\n"
      + fill($t.dest_summary; {skill:$m.skill, gb:$m.gb, doc:$m.doc, none:$m.none}) + "\n"
      + (if $m.n == 0 then "\n" + fill($t.none_found; {h:$m.hours}) + "\n\n" + fill($t.none_hint; {live:$m.live}) + "\n" else "" end)
      + "\n## \($t.lessons_header)\n\n"
      + ($e | sort_by(if .match then 1 else 0 end) | to_entries | map(
          .key as $i | .value as $l
          | "### \($i + 1). \($l.text | gsub("\\s+";" ") | .[0:88])\(if ($l.text|length) > 88 then "…" else "" end)\n\n"
            + "\($l.text)\n\n"
            + "- \($t.origin_label) " + ([$l.origins[] | "`" + . + "`"] | join("; ")) + "\n"
            + (if $l.trunc then "- \($t.trunc)\n" else "" end)
            + (if $l.match then
                 "- \($t.exists_label) `\($l.match.loc)`"
                 + (if ($l.match.ref // "") != "" then " (\($l.match.ref))" else "" end)
                 + " — " + fill($t.exists_words; {common:$l.match.common})
                 + (if ($l.match.dist // 0) > 0 then fill($t.exists_dist; {dist:$l.match.dist}) else "" end)
                 + ": `" + ([$l.match.words[]] | join(", ")) + "`.\n"
               else
                 "- \($t.exists_label) \($t.not_exists)\n"
               end)
            + "- \($t.dest_label) **" + (if $l.dest == "GB" then $t.dest_gb elif $l.dest == "doc" then $t.dest_doc elif $l.dest == "nenhum" then $t.dest_nenhum else $t.dest_skill end) + "** — "
              + (if $l.dest == "GB" then $t.why_gb elif $l.dest == "doc" then $t.why_doc elif $l.dest == "nenhum" then $t.why_nenhum else $t.why_skill end)
              + " (" + fill($t.signals; {skill:$l.scores.skill, gb:$l.scores.gb, doc:$l.scores.doc}) + ").\n"
        ) | join("\n"))
      + "\n\n## \($t.method_header)\n\n"
      + "- " + $t.method_1 + "\n"
      + "- " + $t.method_2 + "\n"
      + "- " + $t.method_3 + "\n"
      + "- " + $t.method_4 + "\n"
  ' > "$OUT"
}

collect_from_delegations
collect_from_live
collect_from_db
merge_lessons
build_units
enrich
write_report

echo "report: $OUT"
echo "lessons: $(jq 'length' "$WORK/enriched.json") | matched: $(jq '[.[]|select(.match!=null)]|length' "$WORK/enriched.json") | unmatched: $(jq '[.[]|select(.match==null)]|length' "$WORK/enriched.json")"
