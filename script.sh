#!/usr/bin/env bash
# =============================================================================
# p1-setup-report.sh
#
# Documents a P1 HDL toolchain setup (Arch Linux + OSS CAD Suite + cocotb venv
# + VerilogEval + Colorlight i9) so it can be replicated on another Arch box.
#
# It is READ-ONLY with respect to your system. It only writes into its own
# output directory. The one thing that touches hardware is a harmless
# `openFPGALoader --detect` (fails quietly if no board is plugged in).
#
# Produces, in ~/p1-hdl-setup-report-<timestamp>/ (and a .tar.gz of it):
#   report.md           full human-readable report (how it works, versions,
#                       locations, checks, raw command output, your configs)
#   replicate.sh        bootstrap script for the new machine
#   replicate.env       the detected values replicate.sh uses (edit if needed)
#   requirements-hw.txt pinned pip freeze of your cocotb venv
#   files/              copies of the config files (udev rule, vetest, repo
#                       sources, CI workflow, shell-rc lines, ...)
#
# Usage:
#   ./p1-setup-report.sh                    # auto-detect the repo (cwd first)
#   ./p1-setup-report.sh --repo ~/p1-hdl    # point at the repo explicitly
#   ./p1-setup-report.sh --verify           # also run ./build.sh and pytest
#                                           # (Verilator + Icarus) and log them
#   ./p1-setup-report.sh --out /some/dir    # choose the output directory
#
# Run it from your normal interactive shell so PATH and groups are the same as
# when you use the toolchain.
# =============================================================================
set -u
export LC_ALL=C
USER="${USER:-$(id -un)}"

REPO=""
VERIFY=0
OUT=""
while [ $# -gt 0 ]; do
  case "$1" in
    --repo)   REPO="${2:-}"; shift 2 ;;
    --verify) VERIFY=1; shift ;;
    --out)    OUT="${2:-}"; shift 2 ;;
    -h|--help) sed -n '2,32p' "$0"; exit 0 ;;
    *) echo "Unknown option: $1" >&2; exit 1 ;;
  esac
done

STAMP="$(date +%Y%m%d-%H%M)"
OUT="${OUT:-$HOME/p1-hdl-setup-report-$STAMP}"
REPORT="$OUT/report.md"
FILES="$OUT/files"
mkdir -p "$FILES" || { echo "Cannot create $OUT" >&2; exit 1; }
: > "$REPORT"

# ------------------------------------------------------------------ helpers --
have() { command -v "$1" >/dev/null 2>&1; }

say() { printf '%s\n' "$*" >> "$REPORT"; }
h2()  { printf '\n## %s\n\n' "$1" >> "$REPORT"; }
h3()  { printf '\n### %s\n\n' "$1" >> "$REPORT"; }

# cmd "shell string": run it, show command + output (truncated, with timeout)
cmd() {
  {
    printf '```console\n$ %s\n' "$1"
    timeout "${T:-20}" bash -c "$1" 2>&1 | head -n "${MAXLINES:-300}"
    printf '```\n\n'
  } >> "$REPORT"
}

# show a file's content in the report
showfile() {
  if [ -f "$1" ]; then
    { printf '`%s`:\n\n```text\n' "$1"; head -n "${2:-200}" "$1"; printf '```\n\n'; } >> "$REPORT"
  else
    say "_\`$1\` not found._"; say
  fi
}

# grab SRC: copy a file/dir into files/ keeping its absolute path
grab() {
  [ -e "$1" ] || return 0
  mkdir -p "$FILES$(dirname "$1")"
  cp -a "$1" "$FILES$1" 2>/dev/null
}

# strip credentials from URLs
scrub() { sed -E 's#(https?://)[^/@ ]+@#\1***@#g'; }

CHECKS="$OUT/.checks"
: > "$CHECKS"
check() { printf '| %s | %s | %s |\n' "$1" "$2" "$3" >> "$CHECKS"; }

# ---------------------------------------------------------------- detection --
# OSS CAD Suite
SUITE=""
if have yosys; then
  SUITE="$(dirname "$(dirname "$(readlink -f "$(command -v yosys)")")")"
fi
[ -z "$SUITE" ] && [ -d "$HOME/tools/oss-cad-suite" ] && SUITE="$HOME/tools/oss-cad-suite"
SUITE_ON_PATH=1
if ! have yosys && [ -n "$SUITE" ] && [ -d "$SUITE/bin" ]; then
  export PATH="$SUITE/bin:$PATH"   # so version checks still work
  SUITE_ON_PATH=0
fi

# Python venv (default location from the guide, else the active one, else search)
VENV=""
for c in "${VIRTUAL_ENV:-}" "$HOME/venvs/hw" "$HOME/venvs"/* "$HOME/.venvs"/*; do
  [ -n "$c" ] && [ -x "$c/bin/python" ] && "$c/bin/python" -c 'import cocotb' 2>/dev/null && { VENV="$c"; break; }
done
VPY="${VENV:+$VENV/bin/python}"

# Repo
if [ -z "$REPO" ]; then
  if [ -d "$PWD/rtl" ] && [ -f "$PWD/build.sh" ]; then
    REPO="$PWD"
  else
    for c in "$HOME/p1-hdl" "$HOME/P1-HDL" "$HOME/projects/p1-hdl" "$HOME/code/p1-hdl" "$HOME/src/p1-hdl"; do
      [ -d "$c/rtl" ] && { REPO="$c"; break; }
    done
  fi
fi
if [ -z "$REPO" ]; then
  REPO="$(find "$HOME" -maxdepth 4 -type f -name build.sh -path '*hdl*' 2>/dev/null | head -n1 | xargs -r dirname)"
fi
[ -n "$REPO" ] && REPO="$(readlink -f "$REPO")"

# VerilogEval
VE=""
for c in "$HOME/src/verilog-eval" "$HOME/src/verilog_eval" "$HOME/verilog-eval"; do
  [ -d "$c" ] && { VE="$c"; break; }
done
VETEST="$(command -v vetest 2>/dev/null || true)"
[ -z "$VETEST" ] && [ -x "$HOME/bin/vetest" ] && VETEST="$HOME/bin/vetest"

# Versions used by checks
VERILATOR_V="$(verilator --version 2>/dev/null | awk '{print $2}')"
IVERILOG_BIN="$(command -v iverilog 2>/dev/null || true)"
IVERILOG_SYS_V="$(/usr/bin/iverilog -V 2>/dev/null | head -n1 | sed -nE 's/.*version ([0-9]+(\.[0-9]+)?).*/\1/p')"
COCOTB_V=""
[ -n "$VPY" ] && COCOTB_V="$("$VPY" -c 'import cocotb;print(cocotb.__version__)' 2>/dev/null)"
UDEV_FILES="$(ls /etc/udev/rules.d/*openfpgaloader* /usr/lib/udev/rules.d/*openfpgaloader* 2>/dev/null)"

# --------------------------------------------------------------- the checks --
if [ -n "$SUITE" ]; then check "OSS CAD Suite present" OK "$SUITE"; else check "OSS CAD Suite present" FAIL "not found"; fi
if [ "$SUITE_ON_PATH" = 1 ] && have yosys; then check "Suite bin/ on PATH" OK "$(command -v yosys)"; else check "Suite bin/ on PATH" WARN "yosys not on PATH in this shell"; fi

SUITE_ENV_SOURCED="$(grep -lE 'oss-cad-suite/environment' ~/.zshrc ~/.zshenv ~/.zprofile ~/.bashrc ~/.profile ~/.config/fish/config.fish ~/.user.zsh ~/.hyde.zshrc 2>/dev/null | tr '\n' ' ')"
if [ -z "$SUITE_ENV_SOURCED" ]; then check "Suite env file NOT sourced in rc files" OK "good: only bin/ on PATH"; else check "Suite env file NOT sourced in rc files" WARN "sourced in: $SUITE_ENV_SOURCED (replaces python3)"; fi

if [ -n "$VERILATOR_V" ] && awk -v v="$VERILATOR_V" 'BEGIN{exit !(v+0>=5.036)}'; then check "Verilator >= 5.036 (cocotb 2.x)" OK "$VERILATOR_V"; else check "Verilator >= 5.036 (cocotb 2.x)" FAIL "${VERILATOR_V:-missing}"; fi
case "$IVERILOG_SYS_V" in 12*) check "/usr/bin/iverilog is v12 (VerilogEval)" OK "$IVERILOG_SYS_V" ;; "") check "/usr/bin/iverilog is v12 (VerilogEval)" FAIL "missing" ;; *) check "/usr/bin/iverilog is v12 (VerilogEval)" WARN "$IVERILOG_SYS_V" ;; esac
check "iverilog first on PATH" INFO "${IVERILOG_BIN:-none} (vetest should use /usr/bin/iverilog explicitly)"
if [ -n "$VENV" ]; then check "cocotb venv" OK "$VENV (python $("$VPY" -V 2>&1 | awk '{print $2}'))"; else check "cocotb venv" FAIL "not found"; fi
case "$COCOTB_V" in 2.*) check "cocotb 2.x" OK "$COCOTB_V" ;; "") check "cocotb 2.x" FAIL "missing" ;; *) check "cocotb 2.x" WARN "$COCOTB_V" ;; esac
if getent group uucp | grep -qw "$USER"; then
  if id -nG | tr ' ' '\n' | grep -qx uucp; then check "User in uucp group" OK "active in this session"; else check "User in uucp group" WARN "added but not active: log out/in"; fi
else check "User in uucp group" FAIL "not a member"; fi
if [ -n "$UDEV_FILES" ]; then check "openFPGALoader udev rule" OK "$(echo $UDEV_FILES)"; else check "openFPGALoader udev rule" WARN "none found (/etc/udev/rules.d, /usr/lib/udev/rules.d)"; fi
if have lsusb && lsusb | grep -qi '0d28:0204'; then check "DAPLink visible (0d28:0204)" OK "board connected"; else check "DAPLink visible (0d28:0204)" INFO "not seen (board unplugged or no lsusb)"; fi
if systemctl is-active --quiet ModemManager 2>/dev/null; then check "ModemManager" WARN "running: can send stray bytes to /dev/ttyACM0"; else check "ModemManager" OK "not running"; fi
if [ -n "$VE" ]; then check "verilog-eval clone" OK "$VE"; else check "verilog-eval clone" FAIL "not found in ~/src"; fi
if [ -n "$VETEST" ]; then
  if grep -q '/usr/bin/iverilog' "$VETEST" 2>/dev/null; then check "vetest script" OK "$VETEST (uses /usr/bin/iverilog)"; else check "vetest script" WARN "$VETEST (does not pin /usr/bin/iverilog)"; fi
else check "vetest script" FAIL "not found"; fi
if [ -n "$REPO" ]; then check "Project repo" OK "$REPO"; else check "Project repo" FAIL "not found (use --repo)"; fi

# ------------------------------------------------------------------- header --
cat >> "$REPORT" <<MD
# P1-HDL setup report

- Generated: $(date -Is)
- Host: $(hostname)
- User: $USER
- Repo analysed: ${REPO:-"(not found)"}
- OSS CAD Suite: ${SUITE:-"(not found)"}
- cocotb venv: ${VENV:-"(not found)"}
- VerilogEval clone: ${VE:-"(not found)"}

MD

cat >> "$REPORT" <<'MD'
## 1. How the setup fits together

```text
                  ┌────────────── laptop (Arch Linux) ──────────────┐
 rtl/*.v ──► yosys (synth_ecp5) ─► build/top.json
                                      │
 board/i9_v72.lpf ───────────────────►│ nextpnr-ecp5 --45k --package CABGA381 --speed 6
                                      ▼
                                 build/top.config ─► ecppack --compress ─► build/top.bit
                                                                              │
                         openFPGALoader -b colorlight-i9 (USB, DAPLink) ◄─────┘
                                      │  loads FPGA SRAM (lost at power-off)
                                      ▼
                        Colorlight i9 v7.2 + Muse Lab extension board
                        (DAPLink programmer + USB serial ► /dev/ttyACM0)

 tests/*.py ─► pytest ─► cocotb 2.x runner ─► Verilator (default) or Icarus (SIM=icarus)
 answers/*.sv + VerilogEval testbenches ─► vetest ─► /usr/bin/iverilog 12 ─► "Mismatches: 0"
 git push ─► GitHub Actions (.github/workflows/sim.yml) ─► OSS CAD Suite + Verilator lint + pytest
```

Pieces and why they are where they are:

| Piece | Where | Why |
|---|---|---|
| Arch packages | pacman | iverilog 12 (VerilogEval needs 12, not 13), gtkwave, picocom, hyperfine, R (P2), base-devel, git, python |
| OSS CAD Suite | `~/tools/oss-cad-suite`, only `bin/` on PATH | Current yosys, nextpnr-ecp5, ecppack, Verilator (>= 5.036 for cocotb 2.x), openFPGALoader. Its `environment` script is deliberately NOT sourced because it replaces python3 and breaks venvs |
| Python venv | `~/venvs/hw` | cocotb, cocotbext-uart, pytest, pyserial, hypothesis, sortedcontainers; kept apart from system Python |
| udev rule + `uucp` group | `/etc/udev/rules.d/70-openfpgaloader.rules` | Non-root USB access to the DAPLink; Arch serial ports belong to `uucp` (no `dialout`/`plugdev`) |
| VerilogEval | `~/src/verilog-eval` | Offline copies of HDLBits-style problems/testbenches for timed tests |
| `vetest` | `~/bin/vetest` | Runs one VerilogEval problem with `/usr/bin/iverilog` and prints `Mismatches:` |
| Repo | see above | `rtl/`, `tests/`, `board/`, `host/`, `answers/`, `build.sh`, CI workflow |

MD

# ------------------------------------------------------------------- checks --
h2 "2. Health checks"
{
  echo '| Check | Status | Detail |'
  echo '|---|---|---|'
  cat "$CHECKS"
  echo
} >> "$REPORT"

# ------------------------------------------------------------------- system --
h2 "3. System"
cmd 'cat /etc/os-release'
cmd 'uname -a'
cmd 'echo "shell: $SHELL"; echo "login shell for $USER: $(getent passwd $USER | cut -d: -f7)"; echo "desktop: ${XDG_CURRENT_DESKTOP:-?} / ${XDG_SESSION_TYPE:-?}"'
cmd 'lscpu | grep -E "Model name|Architecture|^CPU\(s\)"'
cmd 'free -h; echo; df -h "$HOME" /tmp'
cmd 'id; echo; getent group uucp'
cmd 'echo "$PATH" | tr ":" "\n" | nl'

# ----------------------------------------------------------------- packages --
h2 "4. Arch packages"
say "Packages named in the guide (installed version, or missing):"; say
cmd 'for p in base-devel git python iverilog gtkwave picocom hyperfine r tree usbutils openfpgaloader yosys nextpnr verilator; do v=$(pacman -Q "$p" 2>/dev/null) && echo "$v" || echo "$p: NOT installed via pacman"; done'
cmd 'pacman -Qi iverilog | grep -E "^(Name|Version|Install Date|Install Reason)"'
cmd 'pacman -Qm'
h3 "Explicitly installed packages (full list; saved to files/pacman-explicit.txt)"
pacman -Qqe > "$FILES/pacman-explicit.txt" 2>/dev/null
pacman -Qqm > "$FILES/pacman-foreign-aur.txt" 2>/dev/null
cmd 'pacman -Qqe | wc -l | sed "s/$/ explicitly installed packages/"'
cmd 'pacman -Qqm | sed "s/^/AUR\/foreign: /"'
cmd 'grep -E "^(IgnorePkg|IgnoreGroup|HoldPkg)" /etc/pacman.conf || echo "no pacman.conf pins"'

# ---------------------------------------------------------------- OSS CAD ---
h2 "5. OSS CAD Suite (FPGA tools)"
say "- Install location: \`${SUITE:-not found}\`"
say "- Tool binaries come from \`${SUITE:-?}/bin\` (added to PATH in rc files, see section 8)."
say
if [ -n "$SUITE" ]; then
  cmd "ls -la '$SUITE' | head -n 30"
  for f in VERSION version.txt; do [ -f "$SUITE/$f" ] && { showfile "$SUITE/$f"; grab "$SUITE/$f"; }; done
  cmd "du -sh '$SUITE'"
fi
cmd 'ls -la ~/Downloads/oss-cad-suite-linux-x64-*.tgz 2>/dev/null || echo "original tarball not in ~/Downloads"'
h3 "Tool versions and locations"
cmd 'for t in yosys nextpnr-ecp5 ecppack verilator openFPGALoader sby iverilog vvp gtkwave picocom hyperfine R python3 python; do p=$(command -v $t) && printf "%-16s %s\n" "$t" "$(readlink -f $p)" || printf "%-16s NOT FOUND\n" "$t"; done'
cmd 'yosys -V; nextpnr-ecp5 --version 2>&1 | head -n1; verilator --version; openFPGALoader --Version 2>&1 | head -n3; ecppack --help 2>&1 | head -n1'
cmd '/usr/bin/iverilog -V | head -n1; echo "(first iverilog on PATH:) $(command -v iverilog)"; iverilog -V | head -n1'

# ------------------------------------------------------------------- venv ---
h2 "6. Python virtual environment (cocotb)"
if [ -n "$VENV" ]; then
  say "- Location: \`$VENV\`"
  say "- Activate: \`source $VENV/bin/activate\`"
  say
  cmd "cat '$VENV/pyvenv.cfg'"
  cmd "'$VPY' -V; '$VPY' -m pip --version"
  cmd "'$VPY' -m pip freeze"
  "$VPY" -m pip freeze > "$OUT/requirements-hw.txt" 2>/dev/null
  cmd "'$VPY' -c 'import cocotb, cocotb_tools; print(\"cocotb\", cocotb.__version__)'"
else
  say "_No venv with cocotb found. Expected ~/venvs/hw._"; say
fi
cmd 'echo "system python: $(/usr/bin/python3 -V 2>&1)"'

# -------------------------------------------------------- USB / permissions --
h2 "7. USB, serial and permissions"
cmd 'ls -l /etc/udev/rules.d/ /usr/lib/udev/rules.d/ 2>/dev/null | grep -iE "openfpgaloader|70-|daplink|cmsis" || echo "no related rules listed"'
for f in $UDEV_FILES; do showfile "$f" 80; grab "$f"; done
cmd 'lsusb 2>/dev/null | grep -iE "0d28|dapl|cmsis|ftdi|1d50|1a86" || echo "no DAPLink / known adapter currently attached"'
cmd 'ls -l /dev/ttyACM* /dev/ttyUSB* 2>/dev/null || echo "no serial device nodes (board not attached)"'
cmd 'openFPGALoader -b colorlight-i9 --detect'
cmd 'systemctl is-active ModemManager 2>&1; systemctl is-enabled ModemManager 2>&1'

# ----------------------------------------------------------------- rc files --
h2 "8. Shell configuration (only the relevant lines)"
PAT='oss-cad|cad-suite|venvs|VIRTUAL_ENV|HOME/bin|\.local/bin|verilog|cocotb|openFPGALoader|fish_add_path|alias (ve|vet|hdl)'
RCF=""
for f in ~/.zshrc ~/.zshenv ~/.zprofile ~/.bashrc ~/.bash_profile ~/.profile ~/.user.zsh ~/.hyde.zshrc ~/.config/fish/config.fish ~/.config/fish/conf.d/*.fish; do
  [ -f "$f" ] || continue
  m="$(grep -nE "$PAT" "$f" 2>/dev/null)"
  if [ -n "$m" ]; then
    RCF="$RCF $f"
    { printf '`%s`:\n\n```text\n%s\n```\n\n' "$f" "$m"; } >> "$REPORT"
    { echo "### $f"; echo "$m"; echo; } >> "$FILES/shell-rc-relevant-lines.txt"
  fi
done
[ -z "$RCF" ] && say "_No matching lines found in common rc files (PATH may be set elsewhere)._" && say

# ----------------------------------------------------------- VerilogEval ----
h2 "9. VerilogEval and vetest"
if [ -n "$VE" ]; then
  say "- Clone: \`$VE\`"
  cmd "cd '$VE' && git remote -v | sed -E 's#(https?://)[^/@ ]+@#\\1***@#' && git rev-parse HEAD && git log -1 --format='%ci %s' && git status -sb | head -n5"
  cmd "ls '$VE/dataset_spec-to-rtl' | wc -l | sed 's/$/ files in dataset_spec-to-rtl/'"
else
  say "_VerilogEval clone not found._"; say
fi
if [ -n "$VETEST" ]; then
  showfile "$VETEST" 40
  grab "$VETEST"
  cp -a "$VETEST" "$FILES/vetest" 2>/dev/null
fi

# ----------------------------------------------------------------- repo -----
h2 "10. Project repository"
if [ -n "$REPO" ]; then
  say "- Path: \`$REPO\`"; say
  cmd "cd '$REPO' && git remote -v 2>&1 | sed -E 's#(https?://)[^/@ ]+@#\\1***@#' ; git branch -vv 2>&1; echo; git status -sb 2>&1 | head -n 25"
  cmd "cd '$REPO' && git log --oneline -n 25 2>&1"
  h3 "Layout (build artefacts and caches hidden)"
  if have tree; then
    cmd "cd '$REPO' && tree -a -I '.git|sim_build|.pytest_cache|__pycache__|node_modules' --dirsfirst"
  else
    cmd "cd '$REPO' && find . -path ./.git -prune -o -path ./sim_build -prune -o -path ./.pytest_cache -prune -o -name __pycache__ -prune -o -print | sort"
  fi
  h3 "Build outputs and sizes"
  cmd "cd '$REPO' && ls -la build/ 2>/dev/null; echo; du -sh build sim_build .pytest_cache 2>/dev/null; ls -la wave.vcd 2>/dev/null"
  h3 "File contents"
  for f in build.sh board/*.lpf rtl/*.v tests/*.py .github/workflows/*.yml .gitignore README.md board/README.md host/*.py pytest.ini conftest.py pyproject.toml tests/conftest.py; do
    [ -f "$REPO/$f" ] && {
      ext="${f##*.}"; lang=text
      case "$ext" in v) lang=verilog ;; py) lang=python ;; yml) lang=yaml ;; sh) lang=bash ;; md) lang=markdown ;; esac
      { printf '#### `%s`\n\n````%s\n' "$f" "$lang"; head -n 400 "$REPO/$f"; printf '\n````\n\n'; } >> "$REPORT"
    }
  done
  # copy sources (not build products / study answers) into the bundle
  mkdir -p "$FILES/repo"
  tar -C "$REPO" --exclude=.git --exclude=build --exclude=sim_build --exclude=.pytest_cache \
      --exclude=__pycache__ --exclude=wave.vcd --exclude=answers -cf - . 2>/dev/null | tar -C "$FILES/repo" -xf - 2>/dev/null
  say "_Sources copied to \`files/repo/\` (excluding .git, build/, sim_build/, caches, wave.vcd and answers/)._"; say
else
  say "_Repo not found. Re-run with \`--repo /path/to/p1-hdl\`._"; say
fi

# ----------------------------------------------------- optional verification -
h2 "11. Verification run"
if [ "$VERIFY" = 1 ] && [ -n "$REPO" ] && [ -n "$VENV" ]; then
  say "Ran with \`--verify\`. Outputs below (these will rewrite build/ and sim_build/ in the repo)."; say
  T=300 MAXLINES=60 cmd "cd '$REPO' && ./build.sh"
  T=300 MAXLINES=60 cmd "cd '$REPO' && source '$VENV/bin/activate' && pytest -v tests/ 2>&1 | tail -n 25"
  T=300 MAXLINES=60 cmd "cd '$REPO' && source '$VENV/bin/activate' && PATH=\"\$VIRTUAL_ENV/bin:/usr/bin:/bin\" SIM=icarus pytest -v tests/ 2>&1 | tail -n 25"
else
  say "Skipped. Re-run with \`--verify\` to execute \`./build.sh\` and both pytest runs (Verilator and Icarus) and log the results here."; say
fi

# ------------------------------------------------------- deviations notes ----
h2 "12. Differences from the original guide (fill in)"
cat >> "$REPORT" <<'MD'
The script cannot know *why* you deviated, only *what* is on disk. Things in
this setup that commonly differ from the guide, to confirm against the sections
above and annotate here:

- [ ] Python version in the venv vs. CI (`python-version` in `sim.yml`)
- [ ] Extra pip packages beyond `cocotb cocotbext-uart pytest pyserial hypothesis sortedcontainers`
- [ ] `sim.yml` differences (per-module Verilator lint flags such as `-Wno-DECLFILENAME`, `-Wno-PROCASSINIT`, `--top-module`)
- [ ] The `PATH="$VIRTUAL_ENV/bin:/usr/bin:/bin" SIM=icarus pytest ...` form for Icarus runs
- [ ] How the suite's `bin/` was added to PATH (which rc file / HyDE user file)
- [ ] Anything installed from the AUR or built by hand
- [ ] Any pin changes in the LPF or nextpnr flags

My own notes on what I changed and why:

1.
2.
3.
MD

# ------------------------------------------------- replicate.env / script ----
RCSHELL="$(basename "${SHELL:-/bin/bash}")"
SUITE_TGZ="$(ls ~/Downloads/oss-cad-suite-linux-x64-*.tgz 2>/dev/null | head -n1 | xargs -r basename)"
SUITE_DATE="$(echo "$SUITE_TGZ" | sed -nE 's/.*x64-([0-9]{8})\.tgz/\1/p')"
[ -z "$SUITE_DATE" ] && [ -f "$SUITE/VERSION" ] && SUITE_DATE="$(grep -oE '[0-9]{8}' "$SUITE/VERSION" | head -n1)"
REPO_URL=""
[ -n "$REPO" ] && REPO_URL="$(git -C "$REPO" remote get-url origin 2>/dev/null | scrub)"
VE_URL=""; VE_COMMIT=""
[ -n "$VE" ] && VE_URL="$(git -C "$VE" remote get-url origin 2>/dev/null | scrub)" && VE_COMMIT="$(git -C "$VE" rev-parse HEAD 2>/dev/null)"
UDEV_NAME="$(basename "$(echo $UDEV_FILES | awk '{print $1}')" 2>/dev/null)"
[ -z "$UDEV_NAME" ] || [ "$UDEV_NAME" = "." ] && UDEV_NAME=70-openfpgaloader.rules
PY_VER=""; [ -n "$VPY" ] && PY_VER="$("$VPY" -V 2>&1 | awk '{print $2}')"

{
  echo "# values detected on $(hostname) at $(date -Is); edit before running replicate.sh if needed"
  printf 'PACMAN_PKGS=%q\n'   "base-devel git python iverilog gtkwave picocom hyperfine r tree usbutils"
  printf 'SUITE_DIR=%q\n'     "${SUITE:-$HOME/tools/oss-cad-suite}"
  printf 'SUITE_DATE=%q\n'    "$SUITE_DATE"
  printf 'VENV_DIR=%q\n'      "${VENV:-$HOME/venvs/hw}"
  printf 'PY_VER_ORIG=%q\n'   "$PY_VER"
  printf 'VE_URL=%q\n'        "${VE_URL:-https://github.com/NVlabs/verilog-eval}"
  printf 'VE_COMMIT=%q\n'     "$VE_COMMIT"
  printf 'VE_DIR=%q\n'        "${VE:-$HOME/src/verilog-eval}"
  printf 'REPO_URL=%q\n'      "$REPO_URL"
  printf 'REPO_DIR=%q\n'      "${REPO:-$HOME/p1-hdl}"
  printf 'RC_SHELL=%q\n'      "$RCSHELL"
  printf 'UDEV_RULE_NAME=%q\n' "$UDEV_NAME"
} > "$OUT/replicate.env"

cat > "$OUT/replicate.sh" <<'REPL'
#!/usr/bin/env bash
# Rebuild the P1-HDL toolchain on a fresh Arch machine.
# Run from inside the unpacked report bundle directory (next to replicate.env).
# Idempotent: re-running skips what already exists. Needs sudo for pacman/udev.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck disable=SC1091
source "$HERE/replicate.env"
step() { printf '\n==> %s\n' "$*"; }

step "1/7 Arch packages"
sudo pacman -S --needed $PACMAN_PKGS

step "2/7 OSS CAD Suite -> $SUITE_DIR"
if [ -x "$SUITE_DIR/bin/yosys" ]; then
  echo "already installed"
else
  mkdir -p "$(dirname "$SUITE_DIR")"
  TGZ="$(ls "$HOME"/Downloads/oss-cad-suite-linux-x64-*.tgz 2>/dev/null | head -n1 || true)"
  if [ -z "$TGZ" ]; then
    if [ -z "$SUITE_DATE" ]; then
      echo "No tarball in ~/Downloads and SUITE_DATE unknown. Download the newest"
      echo "oss-cad-suite-linux-x64-YYYYMMDD.tgz from"
      echo "https://github.com/YosysHQ/oss-cad-suite-build/releases and re-run."; exit 1
    fi
    TAG="${SUITE_DATE:0:4}-${SUITE_DATE:4:2}-${SUITE_DATE:6:2}"
    TGZ="$HOME/Downloads/oss-cad-suite-linux-x64-$SUITE_DATE.tgz"
    mkdir -p "$HOME/Downloads"
    curl -L -o "$TGZ" "https://github.com/YosysHQ/oss-cad-suite-build/releases/download/$TAG/oss-cad-suite-linux-x64-$SUITE_DATE.tgz"
  fi
  tar -xzf "$TGZ" -C "$(dirname "$SUITE_DIR")"
fi

step "3/7 PATH (only bin/; never source the suite's environment file)"
add_path() {
  local rc="$1" line="$2"
  mkdir -p "$(dirname "$rc")"; touch "$rc"
  grep -qF "$line" "$rc" || echo "$line" >> "$rc"
}
case "$RC_SHELL" in
  fish) add_path "$HOME/.config/fish/config.fish" "fish_add_path $SUITE_DIR/bin"
        add_path "$HOME/.config/fish/config.fish" "fish_add_path $HOME/bin" ;;
  bash) add_path "$HOME/.bashrc" "export PATH=\"$SUITE_DIR/bin:\$HOME/bin:\$PATH\"" ;;
  *)    add_path "$HOME/.zshrc"  "export PATH=\"$SUITE_DIR/bin:\$HOME/bin:\$PATH\"" ;;
esac
export PATH="$SUITE_DIR/bin:$HOME/bin:$PATH"

step "4/7 Python venv -> $VENV_DIR (original python: ${PY_VER_ORIG:-unknown})"
if [ ! -x "$VENV_DIR/bin/python" ]; then
  mkdir -p "$(dirname "$VENV_DIR")"
  python -m venv "$VENV_DIR"
fi
"$VENV_DIR/bin/python" -m pip install --upgrade pip
if [ -s "$HERE/requirements-hw.txt" ]; then
  "$VENV_DIR/bin/python" -m pip install -r "$HERE/requirements-hw.txt"
else
  "$VENV_DIR/bin/python" -m pip install cocotb cocotbext-uart pytest pyserial hypothesis sortedcontainers
fi

step "5/7 USB rule and serial group (uucp)"
RULE_SRC="$(find "$HERE/files" -name "$UDEV_RULE_NAME" 2>/dev/null | head -n1 || true)"
if [ -n "$RULE_SRC" ]; then
  sudo cp "$RULE_SRC" "/etc/udev/rules.d/$UDEV_RULE_NAME"
else
  echo "No saved rule. Get 70-openfpgaloader.rules from the openFPGALoader repo root"
  echo "and copy it to /etc/udev/rules.d/ yourself."
fi
sudo udevadm control --reload-rules && sudo udevadm trigger
sudo usermod -aG uucp "$USER"
echo "NOTE: log out and back in so the uucp group takes effect."

step "6/7 VerilogEval + vetest"
mkdir -p "$(dirname "$VE_DIR")" "$HOME/bin"
if [ ! -d "$VE_DIR/.git" ]; then git clone "$VE_URL" "$VE_DIR"; fi
if [ -n "$VE_COMMIT" ]; then git -C "$VE_DIR" checkout "$VE_COMMIT" || echo "could not pin commit $VE_COMMIT"; fi
if [ -f "$HERE/files/vetest" ]; then
  install -m 755 "$HERE/files/vetest" "$HOME/bin/vetest"
  # make sure the dataset path inside vetest matches this machine
  sed -i "s#^D=.*#D=\"$VE_DIR/dataset_spec-to-rtl\"#" "$HOME/bin/vetest" || true
fi

step "7/7 Project repo -> $REPO_DIR"
if [ -d "$REPO_DIR" ]; then
  echo "already exists"
elif [ -n "$REPO_URL" ]; then
  git clone "$REPO_URL" "$REPO_DIR"
elif [ -d "$HERE/files/repo" ]; then
  mkdir -p "$REPO_DIR"; cp -a "$HERE/files/repo/." "$REPO_DIR/"
fi

step "Verification"
for t in yosys nextpnr-ecp5 ecppack verilator openFPGALoader; do
  printf '%-16s ' "$t"; command -v "$t" || echo MISSING
done
verilator --version
/usr/bin/iverilog -V | head -n1
"$VENV_DIR/bin/python" -c 'import cocotb; print("cocotb", cocotb.__version__)'
cat <<'EOF'

Next:
  1. Log out / in (uucp group), then plug in the board:  lsusb | grep 0d28:0204
  2. openFPGALoader -b colorlight-i9 --detect          (expect LFE5U-45, ID 0x41112043)
  3. cd into the repo:  ./build.sh   and   source <venv>/bin/activate && pytest -v tests/
EOF
REPL
chmod +x "$OUT/replicate.sh"

# ---------------------------------------------------------------- finish ----
rm -f "$CHECKS"
h2 "13. Bundle contents"
cmd "cd '$OUT' && find . -type f | sort | sed 's#^\\./##'"

ARCHIVE="$OUT.tar.gz"
tar -C "$(dirname "$OUT")" -czf "$ARCHIVE" "$(basename "$OUT")" 2>/dev/null

echo
echo "Done."
echo "  Report : $REPORT"
echo "  Bundle : $OUT"
echo "  Archive: $ARCHIVE"
echo
echo "On the new machine: tar xzf $(basename "$ARCHIVE") && cd $(basename "$OUT") && ./replicate.sh"
