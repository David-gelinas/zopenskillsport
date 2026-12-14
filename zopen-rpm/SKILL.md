---
name: zopen-rpm
description: Use when the user wants to turn a z/OS pax file into an RPM with pax2rpm (zopen-pax2rpm), asks how to package a USS-only tool or a hybrid z/OS product (USS + MVS data sets) as an RPM, or hits problems with a pax-to-RPM build such as garbled text files, ASCII/EBCDIC tagging, untagged-file warnings, a "/bin/sh is needed by" install error, "no signature" errors, wrong file modes, GIMUNZIP/ZOAU MVS data set extraction, or pre/post-install scripts and interactive license prompts.
---

# Packaging z/OS Products as RPMs (pax2rpm)

This skill records what was proven packaging pax archives as RPMs on z/OS for both **USS-only tools** (UNIX System Services) and **hybrid packages** (USS files + MVS partitioned data sets). It serves as an authoritative guide and operational rule book.

Supporting files in `scripts/`:

- `scripts/license-pre.sh`: Reusable interactive license prompt template for `%pre` (see Step 7).
- `scripts/gimunzip-post.sh`: Reusable hybrid post-install template for `%post` using ZOAU and `GIMUNZIP` (see Step 7).

**What is and is not inside pax2rpm.** pax2rpm itself contains no license text and no product-specific scripts. Pre- and post-install scriptlets are separate files that you pass to pax2rpm with the `--pre-script` and `--post-script` options. Those two options are supported in `zopen-pax2rpm-oef`.

---

## How to use this skill

1. Answer the user in plain terms. Many users know z/OS, pax, or SMP/E, but not RPM.
2. You cannot run commands on the user's z/OS system. Give exact commands for the user to run and ask them to paste the output.
3. **Command Formatting Rules:** Single-line commands only, one per code block. Never use `<placeholder>` (interpreted by shells as input redirection). Set shell variables for long paths instead (e.g. `R=/path/to/the.rpm`).
4. Separate what was proven from what was not. The "Status" notes below state which is which. Do not claim a step works if it is marked untested.

---

## Background: Packaging Models on z/OS

- **pax archive:** Standard z/OS archive format preserving UNIX file attributes and code page tags (`tool-version.YYYYMMDD_HHMMSS.zos.pax.Z` or `tagged.pax`).
- **RPM:** Package format tracked in the RPM database: versioning, file manifests, automated prerequisites, verification (`rpm -V`), and uninstallation/rollback (`rpm -e`).
- **Spec file:** Recipe `rpmbuild` follows. `zopen-pax2rpm-oef` inspects the pax layout and generates the spec automatically.
- **Delivery Models:**
  1. **USS-Only Products:** 100% UNIX binaries, libraries, scripts, and configuration laid down under `/opt/pkg/` (e.g., Discovery Agent).
  2. **Hybrid Products:** UNIX files delivered under `/opt/pkg/share/<pkg>/misc/` containing SMP/E raw archives and `GIMPAF.XML`, accompanied by an automated `%post` scriptlet that invokes `GIMUNZIP` via ZOAU to extract MVS partitioned data sets (e.g., Software Inventory / IZSAM).

---

## Step 1: Inspect the pax before building

1. Run `export PATH=/zopen/usr/local/altbin:$PATH` at the start of every z/OS session. This puts GNU `find` first. Do not use `export PATH=/bin:$PATH`.
2. Inspect pax contents and file count:
   ```
   pax -f source.pax
   ```
   (For compressed archives, use `pax -zf source.pax.Z`).
3. Check code-page tags. Extract to a scratch directory and inspect text files:
   ```
   ls -T
   ```
4. Verify filesystem capacity before building:
   ```
   df -k .
   ```
   A build needs roughly 200 MB free space for a 60 MB pax archive. Point `--buildroot` at a filesystem with sufficient space to prevent `No space left on device` errors.

---

## Step 2: Code Page Tagging and Encoding Lessons

z/OS files carry code-page tags. RPM requires every file in the pax archive to be tagged properly. Untagged ASCII text files are the leading cause of corrupted or garbled RPMs.

- **ASCII text files** (scripts, `.yaml`, `.md`, `.txt`, `.xml`): Tag `ISO8859-1` before packaging:
  ```
  chtag -tc ISO8859-1 myfile.txt
  ```
- **Binaries and wheels:** Tag with binary flag:
  ```
  chtag -b mybinary
  ```
  **Status, proven:** Builds and installs with untagged binaries or wheels print warnings (`file ... is untagged; its encoding is unspecified`), but the build completes successfully and binary hashes match the pax originals byte-for-byte. Tagging binary files `chtag -b` eliminates untagged warnings.
- **Embedded Scriptlets:** Scriptlet files passed via `--pre-script` or `--post-script` must be converted to `ISO8859-1` before packaging. Embedding EBCDIC text or untagged scripts into spec files causes runtime `EDC5147I Illegal byte sequence` errors during RPM installation.
- **Create pax archive preserving tags:**
  ```
  pax -w -x pax -f tagged.pax .
  ```
  **Status, proven:** `pax -w -x pax` preserves code page tags through a complete round-trip.

### Why Tagging Matters (Proven on z/OS)

- `/bin/sed` reads an untagged ASCII file as EBCDIC and writes back a trailing `0x15` (EBCDIC newline), causing the entire file to be concatenated onto one line.
- When `/bin/sed` processes a tagged `ISO8859-1` file, it converts it to EBCDIC and writes it back tagged `IBM-1047` with an added newline. Because RPM stores Latin-1 conversions, files without trailing newlines gain an extra byte and change their checksum.
- `sha256sum` reads raw bytes regardless of file tags, making cryptographic hashes the most reliable integrity check.

---

## Step 3: Use Guarded Tooling (`zopen-pax2rpm-oef`)

Standard `pax2rpm` runs `sed` across all files to replace `ZOPEN_INSTALL_PREFIX`. The guarded tooling (`zopen-pax2rpm-oef`) checks if the placeholder actually exists before running `sed`.

1. Verify the guard exists in `zopen-pax2rpm-oef`:
   ```
   grep -n "sed -e" zopen-pax2rpm-oef
   ```
   The line must contain:
   `if /bin/sed -e "" "${f}" 2> /dev/null 1>&2 && /bin/grep -q "${orig}" "${f}" 2> /dev/null; then`
2. If the `/bin/grep -q "${orig}"` check is missing, `sed` modifies every file, corrupting binary wheels and adding stray bytes to text files.
3. For non-zopen products containing no `ZOPEN_INSTALL_PREFIX`, the guard skips all files.
   **Status, proven:** With the guard active, non-zopen text and binary files match the source pax byte-for-byte upon installation.

---

## Step 4: Create the Spec and Build the RPM

Run `zopen-pax2rpm-oef` specifying package metadata and optional pre/post scriptlets.

### Example A: USS-Only Package (Discovery Agent)

```
zopen-pax2rpm-oef tagged.pax --name zps-discovery-agent --version 1.0.0 --release 7 --license "IBM" --summary "IBM Z Atlas Discovery Agent" --pre-script license-pre.sh --post-script da-post.sh --output zps-discovery-agent.spec --build-binary --buildroot /tmp/build_da
```

### Example B: Hybrid Package (Software Inventory / IZSAM HAMX110)

```
zopen-pax2rpm-oef izsam.pax --name izsam --version 1.1.0 --release 2 --license "IBM" --summary "IBM Z Software Inventory Discovery" --pre-script izsam-pre.sh --post-script izsam-post.sh --output izsam.spec --build-binary --buildroot /tmp/build_izsam
```

### CLI Option Reference
- `--summary`: Package summary (required).
- `--build-binary`: Builds binary RPM (`.s390x-ibm-zos.rpm`).
- `--build`: Builds both binary and source RPMs.
- `--output <file>`: Output path for the generated `.spec` file.
- `--pre-script <file>`: Inserts shell scriptlet into `%pre`.
- `--post-script <file>`: Inserts shell scriptlet into `%post`.
- `--buildroot <dir>`: Temporary root for staging the build.

---

## Step 5: Verify the RPM Before Installation

Run verification commands against the generated RPM:

1. Inspect package file manifest and paths:
   ```
   rpm -qpl package.s390x-ibm-zos.rpm
   ```
2. Inspect embedded scriptlets (`%pre`, `%post`):
   ```
   rpm -qp --scripts package.s390x-ibm-zos.rpm
   ```
3. Inspect package dependencies:
   ```
   rpm -qpR package.s390x-ibm-zos.rpm
   ```
4. Verify package metadata and checksum:
   ```
   rpm -qpi package.s390x-ibm-zos.rpm
   ```

**Where files land:**
- Target root is `/opt/pkg/`.
- Standard UNIX layouts map `bin/`, `lib/`, `etc/`, `share/`, `man/`, `doc/` to `/opt/pkg/<dir>`.
- Non-standard/hybrid payloads are staged under `/opt/pkg/share/<name>/misc/`.

---

## Step 6: Install, Upgrade, and Known Blockers

### Installation & Removal Commands

- Standard Install:
  ```
  rpm -Uvh --nodeps --nosignature package.s390x-ibm-zos.rpm
  ```
- Verify Installed Files:
  ```
  rpm -V package
  ```
- Uninstall Package:
  ```
  rpm -e package
  ```

### Known Blockers & Proven Workarounds

1. **`/bin/sh is needed by <name>` (Proven Blocker):**
   - *Cause:* Any shell scriptlet in `%pre` or `%post` causes RPM to generate an automatic requirement for `/bin/sh`. While z/OS provides `/bin/sh`, no base RPM package currently provides that capability.
   - *Workaround:* Use `--nodeps` during installation.
   - *Status:* A foundational base OS package (`zos-base-files` / `zos-core`) is planned to satisfy `/bin/sh`.
2. **`does not verify: no signature` (Proven Blocker):**
   - *Cause:* RPM's verify level defaults to `all` (`rpm --eval '%{_pkgverify_level}'` returns `all`). Unsigned packages are rejected.
   - *Workaround:* Use `--nosignature` during testing. Production packages will be signed with GPG keys.
3. **`EDC5147I Illegal byte sequence` (Proven Blocker):**
   - *Cause:* Scriptlets or spec files containing mixed EBCDIC/ASCII encoding.
   - *Workaround:* Convert scriptlets with `iconv -f IBM-1047 -t ISO8859-1 <in> > <out>` and tag with `chtag -tc ISO8859-1`.
4. **Upgrade & Rollback Behavior (Proven):**
   - If `%pre` fails (e.g., user types `no` to license prompt), RPM aborts the transaction immediately and leaves the prior version untouched (`erase skipped`).
   - If `%pre` and `%post` succeed, RPM installs the new version and removes the old release cleanly.

---

## Step 7: Pre- and Post-Install Scriptlet Patterns

### Pattern 1: Interactive License Acceptance Prompt (`%pre`)

Proven in **Discovery Agent** and **IZSAM**. Implemented in `scripts/license-pre.sh`.

- Outputs license agreement text to the terminal.
- Prompts for explicit user confirmation via direct `/dev/tty` reading.
- Fails closed (`exit 1`) unless the input is exactly `yes`/`YES`/`Yes`.

```sh
cat <<'LICENSE_END'
LICENSE AGREEMENT - IBM Open Enterprise Foundation for z/OS
[Insert IPLA / License Terms]
LICENSE_END
printf 'Do you accept these terms? [yes/no]: '
read ANSWER < /dev/tty
case "$ANSWER" in
  yes|YES|Yes) ;;
  *) echo "License not accepted. Installation cancelled."; exit 1 ;;
esac
```

**Key Lessons (Proven):**
- Reading directly from `/dev/tty` prevents piped standard input (`echo yes | rpm ...`) from accidentally accepting licenses.
- **Terminal Input Buffer:** Any leftover trailing newline in the terminal buffer is interpreted as an empty answer, triggering safe rejection. Testers must run commands directly and answer prompts interactively.

---

### Pattern 2: Post-Install USS Permissions and Tagging (`%post`)

Proven in **Discovery Agent (DA)**:
- Applies executable permissions (`chmod +x`) to utility scripts.
- Applies strict permissions (`chmod 600`) to sensitive configurations containing credentials or tokens (`config.yaml`).
- Enforces `ISO8859-1` tagging on configuration and script files.

```sh
D=/opt/pkg/share/zps-discovery-agent/misc
chmod +x $D/run.sh $D/setup_and_verify.sh
chmod 600 $D/config.yaml
chtag -tc ISO8859-1 $D/setup_and_verify.sh $D/run.sh $D/config.yaml
```

*Note on `rpm -V`:* Modifying file permissions during `%post` causes `rpm -V` to report `.M.......` because the installed mode differs from the mode captured at build time in the RPM manifest.

---

### Pattern 3: Hybrid Delivery — MVS Dataset Extraction via GIMUNZIP (`%post`)

Proven in **Software Inventory (IZSAM / HAMX110)**:
- Raw archives, SMPMCS statements, and `GIMPAF.XML` are placed in `/opt/pkg/share/izsam/misc/`.
- `%post` detects ZOAU (`mvscmdauth`), generates temporary `SYSIN` control statements on the fly via `tsocmd` / `decho`, and executes `GIMUNZIP`.
- Extracts partitioned datasets (`IBMUSER.IZSAM.IBM.HAMX110.SMPMCS`, `F1`, `F2`, `F4`) with `IEBCOPY` RC=0.
- Implemented in `scripts/gimunzip-post.sh`.

```sh
if [ -z "$ZOAU_HOME" ] || [ ! -x "$ZOAU_HOME/bin/mvscmdauth" ]; then
    ZOAU_HOME=""
    for _z in /usr/lpp/IBM/zoautil /usr/lpp/IBM/zoau/*; do
        [ -x "$_z/bin/mvscmdauth" ] && ZOAU_HOME="$_z"
    done
fi
if [ -z "$ZOAU_HOME" ]; then
    echo "IZSAM: ERROR: ZOAU (mvscmdauth) not found; set ZOAU_HOME" >&2
    exit 1
fi
PATH="$ZOAU_HOME/bin:$PATH"
export ZOAU_HOME PATH

MISC_DIR="${RPM_INSTALL_PREFIX0:-/opt/pkg}/share/izsam/misc"
[ ! -d "$MISC_DIR" ] && MISC_DIR="/opt/pkg/share/izsam/misc"

PREFIX="${IZSAM_PREFIX:-IBMUSER.IZSAM}"
_USER=$(id -un | tr 'a-z' 'A-Z')
SYSIN_DSN="${_USER}.IZSAM.SYSIN"
SYSUT3_DSN="${_USER}.IZSAM.SYSUT3"
SYSUT4_DSN="${_USER}.IZSAM.SYSUT4"

tsocmd "DELETE '$SYSIN_DSN'" > /dev/null 2>&1
tsocmd "DELETE '$SYSUT3_DSN'" > /dev/null 2>&1
tsocmd "DELETE '$SYSUT4_DSN'" > /dev/null 2>&1

tsocmd "ALLOC DA('$SYSIN_DSN') NEW TRACKS SPACE(1,1) RECFM(F,B) LRECL(80) BLKSIZE(3120)"
decho '<GIMUNZIP>' "$SYSIN_DSN"
decho -a '<ARCHDEF archid="IBM.HAMX110.SMPMCS"' "$SYSIN_DSN"
decho -a "         newname=\"${PREFIX}.IBM.HAMX110.SMPMCS\"/>" "$SYSIN_DSN"
decho -a '<ARCHDEF archid="IBM.HAMX110.F1"' "$SYSIN_DSN"
decho -a "         newname=\"${PREFIX}.IBM.HAMX110.F1\"/>" "$SYSIN_DSN"
decho -a '<ARCHDEF archid="IBM.HAMX110.F2"' "$SYSIN_DSN"
decho -a "         newname=\"${PREFIX}.IBM.HAMX110.F2\"/>" "$SYSIN_DSN"
decho -a '<ARCHDEF archid="IBM.HAMX110.F4"' "$SYSIN_DSN"
decho -a "         newname=\"${PREFIX}.IBM.HAMX110.F4\"/>" "$SYSIN_DSN"
decho -a '</GIMUNZIP>' "$SYSIN_DSN"

mvscmdauth --pgm=GIMUNZIP --smpdir="$MISC_DIR/" --sysin="$SYSIN_DSN" --smpout=* --sysprint=* --sysut3="${SYSUT3_DSN},new,type=seq,primary=50c,secondary=10c" --sysut4="${SYSUT4_DSN},new,type=seq,primary=25c,secondary=5c"

tsocmd "DELETE '$SYSIN_DSN'" > /dev/null 2>&1
tsocmd "DELETE '$SYSUT3_DSN'" > /dev/null 2>&1
tsocmd "DELETE '$SYSUT4_DSN'" > /dev/null 2>&1

if tsocmd "LISTDS '${PREFIX}.IBM.HAMX110.SMPMCS'" > /dev/null 2>&1; then
    echo "IZSAM: MVS datasets extracted successfully under ${PREFIX}.IBM.HAMX110.*"
    exit 0
else
    echo "IZSAM: ERROR: Failed to extract MVS datasets." >&2
    exit 1
fi
```

---

## Step 8: Native Non-ZOAU Research Tracking

For environments where ZOAU is not pre-installed, native alternatives for executing authorized MVS utilities like `GIMUNZIP` from shell scriptlets are being tracked:

- **Candidate:** Invoking `GIMUNZIP` directly via `/bin/tsocmd` or native JCL submission (`/bin/submit`).
- **Challenge:** `GIMUNZIP` requires APF authorization; standard `/bin/tsocmd CALL *(GIMUNZIP)` requires proper steplib and auth configuration.
- **Status:** *Research in progress / untracked proof.* ZOAU `mvscmdauth` remains the proven standard for hybrid packages.

---

## Packaging Matrix Summary

| Feature / Attribute | USS-Only Package (Discovery Agent) | Hybrid Package (IZSAM / Software Inventory) |
| :--- | :--- | :--- |
| **Payload Structure** | UNIX binaries, python wheels, scripts | Raw SMP/E archives + `GIMPAF.XML` + UNIX files |
| **Install Target** | `/opt/pkg/share/<pkg>/` | `/opt/pkg/share/<pkg>/misc/` + MVS partitioned data sets |
| **`%pre` Scriptlet** | Interactive IPLA license prompt (`/dev/tty`) | Interactive IPLA license prompt (`/dev/tty`) |
| **`%post` Scriptlet** | `chmod +x`, `chmod 600`, `chtag -tc ISO8859-1` | ZOAU `mvscmdauth` running `GIMUNZIP` |
| **Verification** | `rpm -V`, `sha256sum` parity | `rpm -V` (USS) + `tsocmd LISTDS` (MVS data sets) |
| **Install Command** | `rpm -Uvh --nodeps --nosignature <rpm>` | `rpm -Uvh --nodeps --nosignature <rpm>` |

---

## References & Pipeline Integration

- **Tooling:** `zopen-pax2rpm-oef`
- **CI/CD Build & Publish:** `ibm_meta/rpm.sh`, `cicd/rpm_pipeline.jenkins`, `cicd/rpmbuild.groovy`, `cicd/publish_rpm.groovy`
- **Entitlement & Distribution Architecture:**
  `ShopZ (Order/License) → Sync Service → Candlepin (Entitlements) → Pulp Content Guards (X.509 Client Certs) ← z/OS Client (DNF5)`
