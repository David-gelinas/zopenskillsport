# Hybrid post-install scriptlet (%post) for GIMUNZIP dataset extraction using ZOAU.
# Pass to pax2rpm with --post-script.
#
# Prerequisite: ZOAU (mvscmdauth) installed on z/OS.
# Extracts MVS partitioned data sets from raw archives installed under /opt/pkg/share/<pkg>/misc/.

if [ -z "$ZOAU_HOME" ] || [ ! -x "$ZOAU_HOME/bin/mvscmdauth" ]; then
    ZOAU_HOME=""
    for _z in /usr/lpp/IBM/zoautil /usr/lpp/IBM/zoau/*; do
        [ -x "$_z/bin/mvscmdauth" ] && ZOAU_HOME="$_z"
    done
fi
if [ -z "$ZOAU_HOME" ]; then
    echo "ERROR: ZOAU (mvscmdauth) not found; please set ZOAU_HOME" >&2
    exit 1
fi
PATH="$ZOAU_HOME/bin:$PATH"
export ZOAU_HOME PATH

# Adjust package name and directories as needed
PKG_NAME="mypackage"
MISC_DIR="${RPM_INSTALL_PREFIX0:-/opt/pkg}/share/${PKG_NAME}/misc"
[ ! -d "$MISC_DIR" ] && MISC_DIR="/opt/pkg/share/${PKG_NAME}/misc"

# Target high-level qualifier / prefix for MVS datasets
PREFIX="${DATASET_PREFIX:-IBMUSER.MYPKG}"
_USER=$(id -un | tr 'a-z' 'A-Z')
SYSIN_DSN="${_USER}.${PKG_NAME^^}.SYSIN"
SYSUT3_DSN="${_USER}.${PKG_NAME^^}.SYSUT3"
SYSUT4_DSN="${_USER}.${PKG_NAME^^}.SYSUT4"

echo "${PKG_NAME}: Extracting MVS datasets into ${PREFIX}.* via GIMUNZIP..."

# Clean up any leftover temporary control datasets
tsocmd "DELETE '$SYSIN_DSN'" > /dev/null 2>&1
tsocmd "DELETE '$SYSUT3_DSN'" > /dev/null 2>&1
tsocmd "DELETE '$SYSUT4_DSN'" > /dev/null 2>&1

# Allocate SYSIN control dataset for GIMUNZIP
tsocmd "ALLOC DA('$SYSIN_DSN') NEW TRACKS SPACE(1,1) RECFM(F,B) LRECL(80) BLKSIZE(3120)"
decho '<GIMUNZIP>' "$SYSIN_DSN"
decho -a '<ARCHDEF archid="IBM.PACKAGE.SMPMCS"' "$SYSIN_DSN"
decho -a "         newname=\"${PREFIX}.SMPMCS\"/>" "$SYSIN_DSN"
decho -a '<ARCHDEF archid="IBM.PACKAGE.F1"' "$SYSIN_DSN"
decho -a "         newname=\"${PREFIX}.F1\"/>" "$SYSIN_DSN"
decho -a '</GIMUNZIP>' "$SYSIN_DSN"

# Invoke GIMUNZIP via ZOAU mvscmdauth
mvscmdauth --pgm=GIMUNZIP --smpdir="$MISC_DIR/" --sysin="$SYSIN_DSN" --smpout=* --sysprint=* --sysut3="${SYSUT3_DSN},new,type=seq,primary=50c,secondary=10c" --sysut4="${SYSUT4_DSN},new,type=seq,primary=25c,secondary=5c"

# Cleanup temporary control datasets
tsocmd "DELETE '$SYSIN_DSN'" > /dev/null 2>&1
tsocmd "DELETE '$SYSUT3_DSN'" > /dev/null 2>&1
tsocmd "DELETE '$SYSUT4_DSN'" > /dev/null 2>&1

# Verify extraction
if tsocmd "LISTDS '${PREFIX}.SMPMCS'" > /dev/null 2>&1; then
    echo "${PKG_NAME}: MVS datasets extracted successfully under ${PREFIX}.*"
    exit 0
else
    echo "${PKG_NAME}: ERROR: Failed to extract MVS datasets." >&2
    exit 1
fi
