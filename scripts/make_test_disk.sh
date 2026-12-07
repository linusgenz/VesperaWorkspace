#!/usr/bin/env bash
set -euo pipefail

IMG_FILE="${1:-disk.img}"
IMG_SIZE_MB=64

echo "[+] Creating empty image (${IMG_SIZE_MB}MB)..."
rm -f "$IMG_FILE"
dd if=/dev/zero of="$IMG_FILE" bs=1M count="$IMG_SIZE_MB" status=none

echo "[+] Creating GPT + FAT32 partition..."
parted --script "$IMG_FILE" mklabel gpt
parted --script "$IMG_FILE" mkpart primary fat32 1MiB 100%
parted --script "$IMG_FILE" set 1 msftdata on

OFFSET=1048576

echo "[+] Formatting FAT32 (without root)..."
mformat -i "$IMG_FILE@@$OFFSET" -F -v "TESTDISK" ::

echo "[+] Creating test.txt inside image..."
TMP_TXT=$(mktemp)

cat << 'EOF' > "$TMP_TXT"
Hello from inside disk.img!
This is a FAT32 filesystem.
EOF

mcopy -i "$IMG_FILE@@$OFFSET" "$TMP_TXT" ::test.txt
rm -f "$TMP_TXT"

echo "[+] Done. Image created: $IMG_FILE"