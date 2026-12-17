#!/usr/bin/env bash
# Ghi chú "có gì mới" của bản Android mới, in ra stdout. Chạy ở gốc repo. $1 = tag bản Android trước (rỗng = chưa có).
# 1) Nội dung các tệp mobile/whatsnew/*.txt mới thêm từ bản trước (trừ android-*.txt, dùng để viết lại bản cũ).
# 2) Commit không kèm tệp ghi chú nào: ghi tên commit, để thay đổi nào cũng có mặt trong nhật ký.
set -euo pipefail
prev=${1:-}
range=${prev:+$prev..}HEAD
files=$(git diff --diff-filter=A --name-only "$range" -- ':(top)mobile/whatsnew/*.txt' | grep -v '/android-' || true)
other=$(for c in $(git rev-list --no-merges "$range" | head -30); do
  git diff-tree --no-commit-id --name-only -r --diff-filter=A "$c" -- ':(top)mobile/whatsnew/*.txt' | grep -q . || git log -1 --format='- %s' "$c"
done | sed -E 's/ \(#[0-9]+\)$//')
for f in $files; do cat "$f"; echo; done
if [ -n "$other" ]; then
  [ -n "$files" ] && echo 'THAY ĐỔI KHÁC'
  echo "$other"; echo
fi
