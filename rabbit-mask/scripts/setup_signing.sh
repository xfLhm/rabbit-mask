#!/bin/bash
# Creates or verifies RabbitMask's persistent local code-signing identity.
# The private key stays in the login keychain and is never written to this repo.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SIGNING_DIR="$ROOT/signing"
PUBLIC_CERT="$SIGNING_DIR/rabbitmask-local-signing.cer"
CERT_NAME="RabbitMask Local Signing"
CERT_ORG="RabbitMask"
DAYS=3650
KEYCHAIN="${RABBITMASK_SIGNING_KEYCHAIN:-$HOME/Library/Keychains/login.keychain-db}"
CREATE=0

usage() {
  cat <<'EOF'
用法：
  scripts/setup_signing.sh --check    校验现有身份与仓库里的公开证书（默认）
  scripts/setup_signing.sh --create   首次创建身份；已有身份时只校验，绝不重建

环境变量 RABBITMASK_SIGNING_KEYCHAIN 可以指定非默认钥匙串。
改变或重建签名身份会让 macOS 要求重新授权；请先备份登录钥匙串。
EOF
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    --check) CREATE=0; shift ;;
    --create) CREATE=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "setup_signing: 未知参数 $1" >&2; usage >&2; exit 2 ;;
  esac
done

say() { printf 'setup_signing: %s\n' "$*"; }
die() { printf 'setup_signing: 错误：%s\n' "$*" >&2; exit 1; }

command -v openssl >/dev/null 2>&1 || die "找不到 openssl"
command -v security >/dev/null 2>&1 || die "找不到 security"
[ -f "$KEYCHAIN" ] || die "找不到登录钥匙串：$KEYCHAIN"
mkdir -p "$SIGNING_DIR"

normalize_sha1() {
  tr '[:lower:]' '[:upper:]' | tr -d ':' | tr -d '[:space:]'
}

fingerprint_from_cert() {
  openssl x509 -inform DER -in "$1" -noout -fingerprint -sha1 2>/dev/null \
    | sed 's/^.*=//' | normalize_sha1
}

first_keychain_cert_pem() {
  security find-certificate -a -c "$CERT_NAME" -p "$KEYCHAIN" 2>/dev/null | head -n 1
}

# The PEM may contain a chain; the leaf comes first. openssl accepts it on stdin.
keychain_fingerprint() {
  security find-certificate -a -c "$CERT_NAME" -p "$KEYCHAIN" 2>/dev/null \
    | openssl x509 -noout -fingerprint -sha1 2>/dev/null \
    | sed 's/^.*=//' | normalize_sha1
}

has_valid_identity() {
  security find-identity -v -p codesigning "$KEYCHAIN" 2>/dev/null \
    | grep -Fq "\"$CERT_NAME\""
}

trust_certificate() {
  local pem="$1"
  say "向用户信任域授予仅用于代码签名的信任"
  security add-trusted-cert -r trustRoot -p codeSign -k "$KEYCHAIN" "$pem"
}

export_public_certificate() {
  local pem="$1"
  openssl x509 -in "$pem" -outform DER -out "$PUBLIC_CERT.tmp"
  mv "$PUBLIC_CERT.tmp" "$PUBLIC_CERT"
}

expected_public_sha=""
keychain_sha="$(keychain_fingerprint || true)"

if [ -f "$PUBLIC_CERT" ]; then
  expected_public_sha="$(fingerprint_from_cert "$PUBLIC_CERT")"
  [ -n "$expected_public_sha" ] || die "公开证书无法读取：$PUBLIC_CERT"
fi

if [ -n "$keychain_sha" ] && [ -n "$expected_public_sha" ] && [ "$keychain_sha" != "$expected_public_sha" ]; then
  die "钥匙串中的证书与仓库公开证书不一致。不会自动替换签名身份；请先恢复原登录钥匙串或备份。"
fi

if [ -n "$keychain_sha" ] && [ -z "$expected_public_sha" ]; then
  [ "$CREATE" -eq 1 ] || die "钥匙串里有身份，但仓库缺少公开证书；请确认该身份后使用 --create 将其固定下来。"
fi

CREATED=0
if [ -z "$keychain_sha" ]; then
  [ -f "$PUBLIC_CERT" ] && die "仓库已经固定了公开证书，但当前钥匙串缺少对应身份。请恢复原签名私钥，不能在这里重新生成。"
  [ "$CREATE" -eq 1 ] || die "尚未建立固定签名身份；首次请使用 --create。"

  WORK="$(mktemp -d "${TMPDIR:-/tmp}/rabbitmask-signing.XXXXXX")"
  chmod 700 "$WORK"
  trap 'rm -rf "$WORK"' EXIT
  cat > "$WORK/cert.cnf" <<EOF
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = ${CERT_NAME}
O = ${CERT_ORG}
[ext]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
EOF
  say "生成自签名代码签名身份（RSA 2048，${DAYS} 天）"
  openssl req -x509 -newkey rsa:2048 -nodes -sha256 -days "$DAYS" \
    -keyout "$WORK/key.pem" -out "$WORK/cert.pem" -config "$WORK/cert.cnf" >/dev/null 2>&1 \
    || die "无法生成密钥和证书"
  P12PASS="$(openssl rand -hex 24)"
  # macOS security cannot read OpenSSL 3's default PKCS#12 MAC; -legacy uses
  # the compatible encoding. This temporary file is deleted on exit.
  openssl pkcs12 -export -legacy -out "$WORK/id.p12" -inkey "$WORK/key.pem" -in "$WORK/cert.pem" \
    -name "$CERT_NAME" -passout "pass:${P12PASS}" >/dev/null 2>&1 \
    || die "无法生成导入用的临时 PKCS#12"
  say "导入登录钥匙串；仅允许 codesign 使用该私钥"
  if ! IMPORT_OUTPUT="$(security import "$WORK/id.p12" -k "$KEYCHAIN" -P "$P12PASS" -T /usr/bin/codesign 2>&1)"; then
    printf '%s\n' "$IMPORT_OUTPUT" >&2
    die "导入签名身份失败"
  fi
  unset P12PASS
  trust_certificate "$WORK/cert.pem"
  has_valid_identity || die "证书已创建，但 codesign 仍看不到有效身份"
  export_public_certificate "$WORK/cert.pem"
  CREATED=1
  keychain_sha="$(fingerprint_from_cert "$PUBLIC_CERT")"
  expected_public_sha="$keychain_sha"
elif ! has_valid_identity; then
  [ "$CREATE" -eq 1 ] || die "钥匙串里有同名证书，但它不是可用的已信任签名身份；使用 --create 只修复信任，不会重建密钥。"
  WORK="$(mktemp -d "${TMPDIR:-/tmp}/rabbitmask-signing.XXXXXX")"
  chmod 700 "$WORK"
  trap 'rm -rf "$WORK"' EXIT
  first_keychain_cert_pem > "$WORK/cert.pem"
  [ -s "$WORK/cert.pem" ] || die "无法从钥匙串导出证书以修复信任"
  local_sha="$(openssl x509 -in "$WORK/cert.pem" -noout -fingerprint -sha1 2>/dev/null | sed 's/^.*=//' | normalize_sha1)"
  [ "$local_sha" = "$keychain_sha" ] || die "读取证书指纹不一致，拒绝修改信任"
  trust_certificate "$WORK/cert.pem"
  has_valid_identity || die "修复信任后仍找不到带私钥的有效签名身份"
fi

[ -f "$PUBLIC_CERT" ] || {
  FIRST_PEM="$(first_keychain_cert_pem)"
  [ -n "$FIRST_PEM" ] || die "无法导出公开证书"
  printf '%s\n' "$FIRST_PEM" > "$SIGNING_DIR/.public-cert.tmp.pem"
  export_public_certificate "$SIGNING_DIR/.public-cert.tmp.pem"
  rm -f "$SIGNING_DIR/.public-cert.tmp.pem"
}

actual_sha="$(fingerprint_from_cert "$PUBLIC_CERT")"
[ "$actual_sha" = "$keychain_sha" ] || die "公开证书与钥匙串身份指纹不一致"
has_valid_identity || die "没有可用于 codesign 的有效签名身份"

if [ "$CREATED" -eq 1 ]; then
  say "已创建并固定签名身份"
else
  say "签名身份与仓库公开证书一致"
fi
printf '  名称：%s\n  证书 SHA-1：%s\n  钥匙串：%s\n' "$CERT_NAME" "$actual_sha" "$KEYCHAIN"
printf '  公开证书：%s\n' "$PUBLIC_CERT"
