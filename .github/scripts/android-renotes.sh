#!/usr/bin/env bash
# Tệp mobile/whatsnew/android-1.0.N.txt thêm/sửa từ bản trước ($1): in "tag<TAB>tệp" để viết lại ghi chú bản đó.
# So với bản trước (không phải lần push trước) nên lượt build bị huỷ giữa chừng cũng không làm sót.
set -euo pipefail
prev=${1:-}
[ -z "$prev" ] && exit 0
for f in $(git diff --name-only --diff-filter=AM "$prev..HEAD" -- ':(top)mobile/whatsnew/android-*.txt'); do
  printf '%s\t%s\n' "$(basename "$f" .txt)" "$f"
done
