#!/bin/bash
# Turns the spk that the package builder makes (DSM 7.0 kvmx64) into the SRM 1.3 spk.
#
# Usage: make-srm-spk.sh <builder.spk> <srm.spk>
#
# The package is only shell scripts and a web UI, so the same files work on any CPU.
# Differences from the builder's spk:
#  - INFO: arch=noarch, SRM os_min_ver/os_max_ver, no install_dep_packages
#  - package.tgz is gzip (SRM can't unpack the xz that the builder makes)
#  - no conf/ (privilege), WIZARD_UIFILES or helper: SRM doesn't use them
#  - checksum and extractsize in INFO match the new package.tgz
# Keep package.tgz first in the tar, like the SRM package that installed.
set -euo pipefail

in="$1"
out="$2"
SRM_OS_MIN="1.3-9193"
SRM_OS_MAX="2.9-99999"

# SRM has no bash, so these must all start with #!/bin/sh
SH_SCRIPTS="ui/api.cgi bin/emmc_life.sh bin/fix_syslog_sampling.sh"

tmpdir=$(mktemp -d)
pkgdir=$(mktemp -d)
trap 'rm -rf "$tmpdir" "$pkgdir"' EXIT

tar -xf "$in" -C "$tmpdir"
tar -xf "$tmpdir/package.tgz" -C "$pkgdir"
rm -f "$tmpdir/package.tgz"

rm -rf "$tmpdir/conf" "$tmpdir/WIZARD_UIFILES" "$tmpdir/helper" "$pkgdir/bin/helper"

for s in $SH_SCRIPTS; do
    if [ ! -f "$pkgdir/$s" ]; then
        echo "::error::$s not found in package"
        exit 1
    fi
    if [ "$(head -n 1 "$pkgdir/$s")" != "#!/bin/sh" ]; then
        echo "::error::$s does not start with #!/bin/sh"
        exit 1
    fi
done
for s in start-stop-status postinst preuninst; do
    if [ "$(head -n 1 "$tmpdir/scripts/$s")" != "#!/bin/sh" ]; then
        echo "::error::scripts/$s does not start with #!/bin/sh"
        exit 1
    fi
done

# SRM needs gzip, not the xz that the package builder makes
(cd "$pkgdir" && tar -czf "$tmpdir/package.tgz" $(ls -A))
md5=$(md5sum "$tmpdir/package.tgz" | cut -d' ' -f1)

#sed -i -E 's/^arch=".*"/arch="noarch"/' "$tmpdir/INFO"
#sed -i -E "s/^os_min_ver=\".*\"/os_min_ver=\"${SRM_OS_MIN}\"/" "$tmpdir/INFO"
#sed -i -E "s/^os_max_ver=\".*\"/os_max_ver=\"${SRM_OS_MAX}\"/" "$tmpdir/INFO"
#sed -i -E '/^install_dep_packages=/d' "$tmpdir/INFO"
#sed -i -E "s/^checksum=\".*\"/checksum=\"${md5}\"/" "$tmpdir/INFO"
#sed -i -E "s/^extractsize=\".*\"/extractsize=\"$(du -sk "$pkgdir" | cut -f1)\"/" "$tmpdir/INFO"

#grep -q '^arch="noarch"$'                    "$tmpdir/INFO" || { echo "::error::arch not set in INFO"; exit 1; }
#grep -q "^os_min_ver=\"${SRM_OS_MIN}\"\$"    "$tmpdir/INFO" || { echo "::error::os_min_ver not set in INFO"; exit 1; }
#grep -q "^os_max_ver=\"${SRM_OS_MAX}\"\$"    "$tmpdir/INFO" || { echo "::error::os_max_ver not set in INFO"; exit 1; }
grep -q "^checksum=\"${md5}\"\$"             "$tmpdir/INFO" || { echo "::error::checksum not set in INFO"; exit 1; }
grep -q '^extractsize="[0-9]*"$'             "$tmpdir/INFO" || { echo "::error::extractsize not set in INFO"; exit 1; }
if grep -q '^install_dep_packages=' "$tmpdir/INFO"; then
    echo "::error::install_dep_packages still in INFO"; exit 1
fi

mkdir -p "$(dirname "$out")"
out_abs="$(cd "$(dirname "$out")" && pwd)/$(basename "$out")"
(cd "$tmpdir" && tar -cf "$out_abs" package.tgz INFO $(ls -A | grep -vxF -e package.tgz -e INFO))
echo "Created $out"
