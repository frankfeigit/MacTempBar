#!/bin/bash
# H1 采集脚本：在每台机器上运行一次。
# 用法：caffeinate -i ./h1_collect.sh <intel-mbp13|m4pro-mbp|m4-mini>
# 前提：sensorprobe 和本脚本放在同一个目录里。笔记本要插着电源，盖子打开。
# 全程大约 9 分钟，期间不要使用电脑。

set -u
NAME="${1:?用法: ./h1_collect.sh <intel-mbp13|m4pro-mbp|m4-mini>}"
DIR="$(cd "$(dirname "$0")" && pwd)"
P="$DIR/sensorprobe"
OUT="$DIR/Fixtures"
mkdir -p "$OUT"

if [ ! -x "$P" ]; then
  echo "找不到 $P，请把脚本和 sensorprobe 放在同一个目录" >&2
  exit 1
fi

dump_series() {
  local phase="$1"
  for i in 1 2 3 4 5; do
    "$P" dump --out "$OUT/$NAME-$phase-$i.json" || echo "dump $phase-$i 失败" >&2
    sleep 1
  done
}

echo "== 记录版本和机器信息"
"$P" version | tee "$OUT/$NAME-version.txt"
"$P" info    | tee "$OUT/$NAME-info.txt"

echo "== 空闲等待 120 秒，请不要操作电脑"
sleep 120
echo "== 空闲采样（5 次）"
dump_series idle

echo "== CPU 满载 100 秒（第 60 秒开始采样）"
"$P" load cpu 100 > /dev/null &
LOAD_PID=$!
sleep 60
dump_series cpuload
wait "$LOAD_PID"

echo "== 冷却 120 秒"
sleep 120

echo "== GPU 满载 100 秒（第 60 秒开始采样）"
"$P" load gpu 100 > /dev/null &
LOAD_PID=$!
sleep 60
dump_series gpuload
wait "$LOAD_PID"

echo "== 生成 diff（用每个阶段的第 3 次采样）"
"$P" diff "$OUT/$NAME-idle-3.json" "$OUT/$NAME-cpuload-3.json" > "$OUT/$NAME-cpu-diff.txt"
"$P" diff "$OUT/$NAME-idle-3.json" "$OUT/$NAME-gpuload-3.json" > "$OUT/$NAME-gpu-diff.txt"

echo "== 打包"
cd "$DIR"
rm -f "fixtures-$NAME.zip"
ditto -c -k --keepParent Fixtures "fixtures-$NAME.zip"
ls -l "fixtures-$NAME.zip"
echo "== 完成：把 $DIR/fixtures-$NAME.zip 发回来"
