#!/usr/bin/env bash
# ============================================================================
#  kalilab.sh —— kalilab 镜像的后台持久构建 + 启停查 + 详细日志
#
#  用法：
#    ./kalilab.sh build [--no-cache]   后台持久构建镜像
#    ./kalilab.sh wait                 阻塞直到构建结束
#    ./kalilab.sh status               构建状态 + 容器状态 + digest
#    ./kalilab.sh up [服务...]         启动（docker compose up -d）
#    ./kalilab.sh down                 停止
#    ./kalilab.sh restart              重启
#    ./kalilab.sh logs [-f] [-n N]     看容器日志
#    ./kalilab.sh blog [-f] [-n N]     看构建日志
#    ./kalilab.sh exec -- 命令         进容器执行
#    ./kalilab.sh digest               打印/记录产物 digest
#
#  所有动作都追加写入 .lab/main.log；构建原始输出在 .lab/build.log。
# ============================================================================
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
STATE="$ROOT/.lab"
IMAGE="kalilab:latest"
BUILD_LOG="$STATE/build.log"
BUILD_PID="$STATE/build.pid"
DIGEST_FILE="$STATE/image.digest"
MAIN_LOG="$STATE/main.log"

mkdir -p "$STATE"

log() {
  printf '%s %s\n' "$(date -u +%FT%TZ)" "$*" | tee -a "$MAIN_LOG"
}

build_alive() {
  [ -f "$BUILD_PID" ] || return 1
  kill -0 "$(cat "$BUILD_PID")" 2>/dev/null
}

compose() {
  docker compose -f "$ROOT/docker-compose.yml" "$@"
}

# 绑定挂载继承宿主目录属主；容器内默认用户 kali 是 uid 1000，
# 目录若属 root 或其他 uid，kali 就写不进 /workspace。启动前强制对齐。
ensure_workspace() {
  mkdir -p "$ROOT/workspace"
  if [ "$(stat -c %u "$ROOT/workspace")" != "1000" ]; then
    sudo chown 1000:1000 "$ROOT/workspace"
    log "workspace 属主已修正为 1000:1000（容器 kali 用户）"
  fi
}

cmd_build() {
  local extra=()
  [ "${1:-}" = "--no-cache" ] && extra=(--no-cache)

  if build_alive; then
    log "build 已在运行 (pid $(cat "$BUILD_PID"))，跳过"
    exit 0
  fi

  log "build 开始 (no-cache=${1:-no})"
  : > "$BUILD_LOG"

  # setsid + nohup：脱离当前会话，shell 退出后构建继续
  setsid nohup bash -c "
    set -o pipefail
    docker buildx build \
      --platform linux/amd64 \
      --provenance=false \
      --sbom=false \
      --pull \
      ${extra[*]+"${extra[@]}"} \
      --tag $IMAGE \
      --load \
      $ROOT
    rc=\$?
    if [ \$rc -eq 0 ]; then
      docker image inspect --format '{{.Id}}' $IMAGE > '$DIGEST_FILE'
      echo \"[kalilab] build OK, image id \$(cat '$DIGEST_FILE')\"
    else
      echo \"[kalilab] build FAILED rc=\$rc\"
    fi
    exit \$rc
  " >> "$BUILD_LOG" 2>&1 &

  echo $! > "$BUILD_PID"
  log "build 已后台启动 pid=$(cat "$BUILD_PID")，日志 $BUILD_LOG"
}

cmd_wait() {
  if ! build_alive; then
    log "没有正在运行的构建"
    exit 1
  fi
  log "等待构建结束 pid=$(cat "$BUILD_PID")"
  while build_alive; do sleep 5; done
  log "构建进程已结束，结果见 $BUILD_LOG 与 $DIGEST_FILE"
}

cmd_status() {
  echo "== build =="
  if build_alive; then
    echo "running  pid=$(cat "$BUILD_PID")"
  else
    echo "idle"
  fi
  [ -f "$DIGEST_FILE" ] && echo "digest  $(cat "$DIGEST_FILE")" || echo "digest  (无)"
  echo
  echo "== compose =="
  compose ps || true
  echo
  echo "== build.log 末尾 =="
  tail -n 15 "$BUILD_LOG" 2>/dev/null || echo "(空)"
}

cmd_up()    { ensure_workspace; log "up $*";    compose up -d "$@"; }
cmd_down()  { log "down";     compose down; }
cmd_restart() { log "restart"; compose restart; }

cmd_logs() {
  local follow=() tail="100"
  while [ $# -gt 0 ]; do
    case "$1" in
      -f) follow=(--follow) ;;
      -n) tail="$2"; shift ;;
      *)  tail="$1" ;;
    esac
    shift
  done
  compose logs --tail "$tail" "${follow[@]}"
}

cmd_blog() {
  local follow=() tail="100"
  while [ $# -gt 0 ]; do
    case "$1" in
      -f) follow=(--follow) ;;
      -n) tail="$2"; shift ;;
      *)  tail="$1" ;;
    esac
    shift
  done
  tail -n "$tail" "${follow[@]+"${follow[@]}"}" "$BUILD_LOG"
}

cmd_exec() {
  [ "${1:-}" = "--" ] && shift
  compose exec kali bash -lc "$*"
}

cmd_digest() {
  if [ -f "$DIGEST_FILE" ]; then
    cat "$DIGEST_FILE"
  else
    docker image inspect --format '{{.Id}}' "$IMAGE" 2>/dev/null || echo "(无产物)"
  fi
}

case "${1:-}" in
  build)   shift; cmd_build "$@" ;;
  wait)    cmd_wait ;;
  status)  cmd_status ;;
  up)      shift; cmd_up "$@" ;;
  down)    cmd_down ;;
  restart) cmd_restart ;;
  logs)    shift; cmd_logs "$@" ;;
  blog)    shift; cmd_blog "$@" ;;
  exec)    shift; cmd_exec "$@" ;;
  digest)  cmd_digest ;;
  *)
    sed -n '2,20p' "${BASH_SOURCE[0]}"
    exit 1
    ;;
esac