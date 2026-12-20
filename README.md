# kali-lab：kali-rolling 全工具 + XFCE + noVNC + 中文输入法

本目录是 `KALI-ROLLING-DOCKER-BEST-PRACTICE.md` 那条唯一路线的落地实现，在
`kali-linux-everything` 之上额外叠加 XFCE 桌面、noVNC 浏览器访问、fcitx5 中文输入法。

## 文件

| 文件 | 作用 |
| --- | --- |
| `Dockerfile` | 基座 digest 固定 + 全集合元包 + 开发链 + XFCE + fcitx5 + noVNC |
| `s6/` | s6-overlay 服务树：vnc-init / xvnc / novnc / caddy / postgres / msfdb-init |
| `xstartup` | VNC 会话启动：XFCE4 桌面 + fcitx5 拼音默认配置 |
| `Caddyfile` | Caddy 统一入口：`:80`、日志轮转、`/healthz`、import 片段目录 |
| `conf.d/*.caddyfile` | 每个内部服务一个路径反代片段 |
| `docker-compose.yml` | 端口、卷、健康检查、`platform: linux/amd64` |
| `.dockerignore` | 只把三个构建文件送进上下文 |

## 脚本 kalilab.sh

后台持久构建 + 启停查 + 日志，全部状态落在 `.lab/`：

```bash
./kalilab.sh build            # 后台构建（setsid+nohup，shell 退出不中断）
./kalilab.sh build --no-cache
./kalilab.sh wait             # 阻塞到构建结束
./kalilab.sh status           # 构建/容器/digest 三合一
./kalilab.sh up               # compose up -d
./kalilab.sh down
./kalilab.sh restart
./kalilab.sh logs -f -n 200   # 容器日志
./kalilab.sh blog -f          # 构建日志
./kalilab.sh exec -- nvidia-smi
./kalilab.sh digest           # 产物 image id
```

每个动作都追加写 `.lab/main.log`；构建原始输出在 `.lab/build.log`；
构建成功后产物 image id 写入 `.lab/image.digest`。

## 构建

```bash
cd /home/biubush/apps/kali-lab

docker buildx build \
  --platform linux/amd64 \
  --provenance=false \
  --sbom=false \
  --pull \
  --tag kalilab:latest \
  --load \
  .
```

`--provenance=false --sbom=false` 必须保留，否则产物变成带 attestation 的
index manifest，digest 语义会被污染。

构建耗时较长、磁盘占用大（everything 解压后 30–40 GB，加桌面再涨一截），
构建机请预留 **≥ 80 GB** 空闲。

## 构建后立刻固定产物 digest

```bash
docker image inspect --format '{{index .RepoDigests 0}}' \
  kalilab:latest
```

把结果写进版本记录，此后部署一律引用产物 digest 而不是 tag。

## 运行

```bash
docker run --rm -it \
  --platform linux/amd64 \
  -p 2222:22 \
  -p 8080:80 \
  -e VNC_PASSWORD=kali \
  --cap-add NET_ADMIN --cap-add NET_RAW --cap-add SYS_ADMIN \
  --device /dev/net/tun \
  --security-opt seccomp=unconfined \
  -v "$PWD/workspace:/workspace" \
  --gpus all \
  kalilab:latest
```

或用 compose：

```bash
docker compose up -d --build
```

浏览器打开 <http://localhost:8080/vnc/>（经 Caddy 反代），口令默认 `kali`。
6080 不对外暴露。

## SSH 与默认用户

默认用户是 `kali`（密码 `kali`），**不是 root**；`sudo` 免密
（`/etc/sudoers.d/90-kali` 里的 `kali ALL=(ALL) NOPASSWD:ALL`）。
`PermitRootLogin no` 写在 `/etc/ssh/sshd_config.d/50-kali-lab.conf`。

```bash
ssh -p 2222 kali@localhost        # 密码 kali
docker exec -it kali-lab bash     # 直接进容器，已是 kali
```

sshd 由 s6 的 `sshd` 服务管理，主机密钥由 oneshot `sshd-init` 生成。

## 服务管理（s6-overlay）

容器内所有常驻服务由 s6-overlay（v3.2.3.2，sha256 固定）统一管理，
`ENTRYPOINT` 是 `/init`，不再有自己的 entrypoint 脚本。

| 服务 | 类型 | 作用 | 依赖 |
| --- | --- | --- | --- |
| `vnc-init` | longrun | 写 VNC 口令、建日志目录、把 DISPLAY/locale/输入法变量写入 `/run/s6/container_environment`，随后 `sleep infinity` 常驻 | — |
| `xvnc` | longrun | TigerVNC / Xvnc（只拉 X server，不启动桌面） | vnc-init |
| `xfce` | longrun | 调 `/etc/X11/xstartup` 启动 XFCE 会话（dbus-run-session 统一总线 + fcitx5） | xvnc |
| `novnc` | longrun | noVNC WebSocket 代理 | xvnc |
| `caddy` | longrun | 路径反代入口 | — |
| `postgres` | longrun | Metasploit 数据库 | — |
| `msfdb-init` | oneshot | 初始化 msfdb | postgres |
| `sshd-init` | oneshot | 生成 ssh 主机密钥 | — |
| `sshd` | longrun | OpenSSH 服务端 | sshd-init |

每个 longrun 的输出都经 `s6-log` 轮转落盘到 `/var/log/s6/<服务名>/`。

常用控制：

```bash
docker exec kali-lab s6-rc -a list                 # 全部服务状态
docker exec kali-lab s6-svc -r /run/s6/services/caddy        # 重启 caddy
docker exec kali-lab s6-svc -d /run/s6/services/novnc        # 停 novnc
docker exec kali-lab s6-svc -u /run/s6/services/novnc        # 起 novnc
tail -f /var/log/s6/caddy/current                   # 看日志
```

信号由 s6 转发，`docker stop` 会优雅关停全部服务。

### 服务树是挂载进去的数据，不是烧死的

compose 把宿主目录 `./s6/` 挂到容器内的 `/etc/s6-overlay/s6-rc.d`。
s6-rc 在 `/init` 时读的就是这个目录，所以**改挂载内容 = 改启动行为**，
不需要重新构建镜像：

- 增删服务：在 `./s6/` 下增删一个目录（含 `type` 与 `run`）
- 改依赖链：编辑该服务目录下 `dependencies.d/<依赖名>` 空文件，增删即可
- 改启停集合：编辑 `./s6/user/contents.d/<服务名>` 空文件
- 改完生效：`docker restart kali-lab`（s6-rc 只在启动时读盘）

镜像里 `COPY s6/ /etc/s6-overlay/s6-rc.d/` 只是**未挂载时的兜底默认值**；
一旦挂载，挂载内容完全接管。

新增一个服务的完整配方：

```bash
mkdir -p s6/myapp/dependencies.d
echo longrun > s6/myapp/type
cat > s6/myapp/run <<'EOF'
#!/command/execlineb -P
pipeline { myapp-binary --config /etc/myapp.conf }
s6-log -b n20 s1048576 /var/log/s6/myapp
EOF
chmod +x s6/myapp/run
echo myapp > s6/user/contents.d/myapp
# 若依赖 postgres，再加：echo postgres > s6/myapp/dependencies.d/postgres
docker restart kali-lab
```

注意挂载会覆盖镜像默认值，所以 `./s6/` 必须保持自包含：
想保留某个内置服务，就把它的目录一并放在 `./s6/` 里。

## Caddy 路径反向代理

Caddy 从官方 stable apt 仓库安装（`dl.cloudsmith.io/public/caddy/stable`），
始终取最新稳定版；构建时把 `caddy version` 写进 `/etc/caddy-version` 备查。

约定：

- `Caddyfile` 与 `conf.d/` 由 compose 挂载进 `/etc/caddy/`，改完 `caddy reload` 即生效，不用重建镜像
- 内部 web 服务只监听 `127.0.0.1:<port>`，不直接对外暴露
- 每个服务在 `/etc/caddy/conf.d/` 放一个 `*.caddyfile` 片段
- 片段用 `handle_path /<前缀>/*` 剥掉前缀再 `reverse_proxy`
- 新增服务只需新增片段文件，主 `Caddyfile` 不用动

已内置片段：

| 片段 | 路径 | 目标 |
| --- | --- | --- |
| `00-novnc.caddyfile` | `/vnc/*` | `127.0.0.1:6080` |
| `10-example.caddyfile` | 注释模板 | — |

验证：

```bash
curl -s http://localhost:8080/healthz          # 期望 ok
curl -sI http://localhost:8080/vnc/vnc.html    # 期望 200
```

改完片段热加载，不用重启容器：

```bash
docker exec kali-lab caddy reload --config /etc/caddy/Caddyfile --adapter caddyfile
```

## GPU

镜像里只装**用户态**：NVIDIA 官方 apt 仓库的 `cuda-toolkit-12-9`（钉死；
提供 `nvcc`、`libnvrtc` 等，hashcat 的 CUDA 后端与 CUDA 开发都需要）、
`clinfo`、`ocl-icd-libopencl1`。选 12.9 是因为它是 12.x 末代、驱动门槛低
（>=525）、且保留 Maxwell/Pascal/Volta 支持；CUDA 13 已砍掉这些卡。
要换版本改 Dockerfile 的 `ARG CUDA_TOOLKIT_PKG`。
实际生效版本看容器内 `/etc/cuda-version`。
Debian/Kali 自带的 `nvidia-cuda-toolkit` 已于
2026-09-28 从 kali-rolling 移除，不能再依赖。驱动本体在宿主，由
nvidia-container-toolkit 在运行时注入 `libcuda`、`nvidia-smi`、OpenCL ICD，
所以镜像里**不装** nvidia 驱动，避免与宿主驱动版本冲突。

镜像已内置两个 toolkit 读取的环境变量：

- `NVIDIA_VISIBLE_DEVICES=all`
- `NVIDIA_DRIVER_CAPABILITIES=compute,utility,graphics,video,display`
  （默认只有 `utility,compute`；补上 graphics/video/display 让 XFCE 与编解码走 GPU）

宿主前置条件：NVIDIA 驱动 + nvidia-container-toolkit。

`docker run` 用 `--gpus all`；compose 用 `deploy.resources.reservations.devices`
（`capabilities: [gpu]` 必填，`count` 与 `device_ids` 互斥）。

验证：

```bash
docker exec kali-lab nvidia-smi          # toolkit 注入的 nvidia-smi
docker exec kali-lab clinfo | head       # ICD loader 能看到 NVIDIA platform
docker exec kali-lab hashcat -I          # 应出现 CUDA Info / OpenCL Info 段
docker exec kali-lab hashcat -b -m 0     # 真编译真跑一遍
```

版本约束（hashcat 官方 FAQ）：CUDA Toolkit 比宿主驱动新会坏；
CUDA 13 的 NVRTC 只接受 `compute_75+`，老卡（Maxwell/Pascal/Volta）需要更老的 Toolkit。
`nvidia-smi` 里的 "CUDA Version" 是**驱动**能力，不是镜像内 Toolkit 版本。

## 中文输入法

- 引擎：fcitx5 + `fcitx5-chinese-addons`（拼音）
- `im-config -n fcitx5` 已在镜像里设为默认
- `xstartup` 预写了 `~/.config/fcitx5/profile`，默认布局 `keyboard-us` + `pinyin`，
  不会首次弹配置向导
- 会话环境变量 `GTK_IM_MODULE/QT_IM_MODULE/XMODIFIERS/SDL_IM_MODULE` 同时写进了
  Dockerfile 的 `ENV` 和 `xstartup`，`docker exec` 进去也生效
- 切换中英文：默认 `Ctrl+Space`
- 字体：`fonts-noto-cjk`、`fonts-wqy-microhei`、`fonts-wqy-zenhei` 已装

想换英文界面，把 `LANG`/`LC_ALL` 改回 `en_US.UTF-8` 再进容器即可，
两个 locale 都已在镜像里生成。默认已是 `zh_CN.UTF-8`：`/etc/locale.conf`、
`/etc/environment`、`/etc/profile.d/zz-gui-env.sh` 与各 `.bashrc` 都已固化
`DISPLAY=:1` + 中文 locale + fcitx5 变量，`docker exec` 进去即生效。
会话内还预装了 `xdotool`、`wmctrl`、`scrot`、`xinput`、`ffmpeg`、
`python3-pyautogui` 供 GUI 自动化与截屏/录制。

## 升级基座

官方镜像每周重建，digest 每周漂移。升级时：

```bash
curl -s 'https://hub.docker.com/v2/repositories/kalilinux/kali-rolling/tags/amd64' \
  | jq -r '.images[0] | "\(.digest)  \(.last_pushed)"'
```

改 `Dockerfile` 里 `FROM` 的 digest 与 `ARG KALI_BASE_DIGEST`，重新构建，
再重新固定产物 digest。不要就地升级容器。

## 已知注意点

- 基座带 `policy-rc.d(exit 101)`，dpkg 不会自启服务；常驻服务全部由 s6-overlay 拉起。
- `./workspace` 绑定挂载进容器 `/workspace`，属主必须是 uid 1000（容器内 `kali` 用户），否则 `kali` 写不进去。`kalilab.sh up` 会自动修正；手动 `docker compose up` 时请自查 `stat -c %u workspace`。
- 容器内没有 systemd，别写 `systemctl`。
- 容器内没有 systemd，别写 `systemctl`；常驻服务一律进 `s6/` 服务树。
- 无线类工具（`aircrack-ng`、`reaver`、`wifite`）还需要宿主把无线网卡交给容器，
  或改用 `--net=host`。