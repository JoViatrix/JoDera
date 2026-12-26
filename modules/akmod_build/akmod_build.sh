#!/usr/bin/env bash
# Rebuild every installed akmod-* package for the kernel of the image, sign the
# modules with the Secure Boot (MOK) key, then remove the akmods and build tools.
#
# Option:
#   cert:  public certificate (DER) matching the signing key
#
# The private key is only read from its secret mount, never copied. Modules are
# compiled as the unprivileged "akmods" user, and the resulting packages are
# installed without running their scripts, as the key is readable by root here.

set -euo pipefail

SIGNING_KEY="/tmp/secrets/kmod-signing.key"
CERT="$(jq -r '.cert // "/etc/pki/akmods/certs/akmods-ublue.der"' <<<"$1")"

die() { echo "ERROR: $*" >&2; exit 1; }

### Check the key
[[ -s "$SIGNING_KEY" ]] || die "signing key is missing or empty: is the KMOD_SIGNING_KEY secret set?"
[[ -s "$CERT" ]] || die "certificate $CERT not found"
KEY_PUB="$(openssl pkey -in "$SIGNING_KEY" -passin pass: -pubout)" || die "signing key is not a valid unencrypted PEM key"
CERT_PUB="$(openssl x509 -in "$CERT" -noout -pubkey)" || die "cannot read certificate $CERT"
[[ "$KEY_PUB" == "$CERT_PUB" ]] || die "signing key does not match $CERT"
SIGNER="$(openssl x509 -in "$CERT" -noout -subject -nameopt multiline | sed -n 's/^ *commonName *= //p')"

### Kernel of the image (the running one belongs to the build host)
readarray -t KERNELS < <(rpm -q kernel-core --qf '%{VERSION}-%{RELEASE}.%{ARCH}\n')
(( ${#KERNELS[@]} == 1 )) || die "expected exactly one kernel, found: ${KERNELS[*]}"
KERNEL="${KERNELS[0]}"
SIGN_FILE="/usr/src/kernels/${KERNEL}/scripts/sign-file"
[[ -x "$SIGN_FILE" ]] || die "kernel-devel-${KERNEL} is not installed"

### Installed akmods
shopt -s nullglob
SOURCES=(/usr/src/akmods/*-kmod.latest)
(( ${#SOURCES[@]} )) || die "no akmod package is installed"

chmod 1777 /tmp /var/tmp
WORKDIR="$(mktemp -d)"
trap 'rm -rf "$WORKDIR"' EXIT
chmod 755 "$WORKDIR"

runuser -u akmods -- test ! -r "$SIGNING_KEY" || die "the signing key is readable by the build user"

### Build
NAMES=()
for source in "${SOURCES[@]}"; do
  name="$(basename "$source" -kmod.latest)"
  NAMES+=("$name")
  echo "Building ${name} for kernel ${KERNEL}"
  install -d -o akmods -g akmods "${WORKDIR}/${name}"
  runuser -u akmods -- akmodsbuild --quiet --kernels "$KERNEL" \
    --outputdir "${WORKDIR}/${name}" --logfile "${WORKDIR}/${name}/build.log" \
    "$(realpath "$source")" \
    || { cat "${WORKDIR}/${name}/build.log" >&2; die "building ${name} failed"; }
done

### Install
readarray -t RPMS < <(find "$WORKDIR" -name "kmod-*-${KERNEL}-*.rpm" ! -name '*debuginfo*')
(( ${#RPMS[@]} == ${#NAMES[@]} )) || die "expected ${#NAMES[@]} packages, built: ${RPMS[*]}"
# Built just above, so there is no package signature to check
rpm -Uvh --noscripts --notriggers --define "_pkgverify_level digest" "${RPMS[@]}"

### Sign
for name in "${NAMES[@]}"; do
  FILES=("/usr/lib/modules/${KERNEL}/extra/${name}"/*.ko*)
  (( ${#FILES[@]} )) || die "${name} did not install any module"
  for file in "${FILES[@]}"; do
    case "$file" in
      *.ko) ko="$file" ;;
      *.ko.xz) xz -d "$file"; ko="${file%.xz}" ;;
      *) die "unsupported module compression: ${file}" ;;
    esac
    "$SIGN_FILE" sha256 "$SIGNING_KEY" "$CERT" "$ko"
    # The kernel cannot read the default checksum of xz
    [[ "$file" == "$ko" ]] || xz --check=crc32 --lzma2=dict=1MiB "$ko"
    [[ "$(modinfo -F signer "$file")" == "$SIGNER" ]] || die "${file} is not signed by ${SIGNER}"
    echo "Signed ${file} (${SIGNER})"
  done
done

### Remove the akmods, and the build tools they pulled in
dnf remove -y "${NAMES[@]/#/akmod-}" akmods "kernel-devel-${KERNEL}"
userdel akmods 2>/dev/null || true
groupdel akmods 2>/dev/null || true
rm -rf /var/cache/akmods /var/log/akmods /run/akmods /usr/src/akmods

for name in "${NAMES[@]}"; do
  rpm -q "kmod-${name}-${KERNEL}" || die "kmod-${name} was removed with the build tools"
done
[[ "$(rpm -q kernel-core --qf '%{VERSION}-%{RELEASE}.%{ARCH}')" == "$KERNEL" ]] || die "the kernel changed during the build"
depmod -a "$KERNEL"
