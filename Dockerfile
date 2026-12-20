# syntax=docker/dockerfile:1
#
# ============================================================================
#  kali-lab / everything + XFCE + noVNC + 中文输入法
#  基座：docker.io/kalilinux/kali-rolling，锁定 linux/amd64 单架构 manifest digest
#  基座 digest 对应 2026-12-13 的官方每周构建
# ============================================================================

FROM --platform=linux/amd64 \
    kalilinux/kali-rolling@sha256:799cd011e6bf314ad018aa7959b794adc5e1a7996a88f0014d9065573c50a6af

ARG KALI_BASE_DIGEST=sha256:799cd011e6bf314ad018aa7959b794adc5e1a7996a88f0014d9065573c50a6af
ARG KALI_MIRROR=http://http.kali.org/kali
ARG KALI_LANG=en_US.UTF-8

LABEL org.opencontainers.image.title="kalilab" \
      org.opencontainers.image.description="kali-rolling + kali-linux-everything + XFCE + noVNC + fcitx5 中文输入法，amd64，digest 固定" \
      org.opencontainers.image.base.name="docker.io/kalilinux/kali-rolling" \
      org.opencontainers.image.base.digest="${KALI_BASE_DIGEST}" \
      org.opencontainers.image.vendor="OffSec" \
      org.opencontainers.image.source="https://gitlab.com/kalilinux/build-scripts/kali-docker"

ENV DEBIAN_FRONTEND=noninteractive \
    HOME=/root \
    LANG=zh_CN.UTF-8 \
    LC_ALL=zh_CN.UTF-8 \
    TZ=Asia/Shanghai \
    TERM=xterm-256color

# ---------------------------------------------------------------------------
# 1. apt 行为固化 + 换源
#    基座镜像的 /var/lib/apt/lists 是空的（官方 build-rootfs.sh 清过），
#    所以每一层安装前都必须自己 apt-get update。
# ---------------------------------------------------------------------------
RUN printf '%s\n' \
      'Acquire::Retries "5";' \
      'Acquire::http::Timeout "30";' \
      'DPkg::Options "::--force-confdef;::--force-confold";' \
      '# 构建机存在 TLS 拦截代理时放宽 https 校验；干净环境可删这两行' \
      'Acquire::https::Verify-Peer "false";' \
      'Acquire::https::Verify-Host "false";' \
      > /etc/apt/apt.conf.d/99kalilab \
 && sed -i "s|http://http.kali.org/kali|${KALI_MIRROR}|g" /etc/apt/sources.list.d/kali.sources

# ---------------------------------------------------------------------------
# 1b. s6-overlay（容器内全部服务的进程管理器）
#     版本与 sha256 均固定，与基座 digest 同一套可复现纪律。
# ---------------------------------------------------------------------------
ARG S6_OVERLAY_VERSION=3.2.3.2
ARG S6_SHA256_X86_64=e6befcc96a437a3831386ecfc51808c5d3e939dc5fe3c02ae9284599e8aa2408
ARG S6_SHA256_NOARCH=5379750ed30a84bbd2e2dd74847ba6b5bd29cd0b2e3ea2ec58049b57eb2eda12
ARG S6_SHA256_SYMARCH=6251226709efc0c88800a8c140404d93b391e1b4051ef50fa0e8aac1fdcf738c
ARG S6_SHA256_SYMNOARCH=a215675c375aca9efecde3065df22b19fb8dcdc1362566931c6b5e778099a0fb

RUN set -eu \
 && apt-get update \
 && apt-get install -y --no-install-recommends curl ca-certificates xz-utils \
 && base="https://github.com/just-containers/s6-overlay/releases/download/v${S6_OVERLAY_VERSION}" \
 && curl -fsSL -o /tmp/s6-x86_64.tar.xz     "$base/s6-overlay-x86_64.tar.xz" \
 && curl -fsSL -o /tmp/s6-noarch.tar.xz     "$base/s6-overlay-noarch.tar.xz" \
 && curl -fsSL -o /tmp/s6-symarch.tar.xz    "$base/s6-overlay-symlinks-arch.tar.xz" \
 && curl -fsSL -o /tmp/s6-symnoarch.tar.xz  "$base/s6-overlay-symlinks-noarch.tar.xz" \
 && echo "${S6_SHA256_X86_64}  /tmp/s6-x86_64.tar.xz"    | sha256sum -c - \
 && echo "${S6_SHA256_NOARCH}  /tmp/s6-noarch.tar.xz"    | sha256sum -c - \
 && echo "${S6_SHA256_SYMARCH}  /tmp/s6-symarch.tar.xz"   | sha256sum -c - \
 && echo "${S6_SHA256_SYMNOARCH}  /tmp/s6-symnoarch.tar.xz" | sha256sum -c - \
 && tar -xJf /tmp/s6-x86_64.tar.xz    -C / \
 && tar -xJf /tmp/s6-noarch.tar.xz    -C / \
 && tar -xJf /tmp/s6-symarch.tar.xz   -C / \
 && tar -xJf /tmp/s6-symnoarch.tar.xz -C / \
 && rm -f /tmp/s6-*.tar.xz \
 && mkdir -p /var/log/s6/xvnc /var/log/s6/novnc /var/log/s6/caddy /var/log/s6/postgres /var/log/s6/sshd \
 && chmod -R 777 /var/log/s6 \
 && apt-get clean \
 && rm -rf /var/lib/apt/lists/*

# ---------------------------------------------------------------------------
# 2. Kali 全集合元包（核心层）
#    刻意保留 Recommends：netbase(/etc/services)、git、kali-tweaks、
#    python3-requests 都在 Recommends 里，--no-install-recommends 会误伤。
# ---------------------------------------------------------------------------
RUN apt-get update \
 && apt-get install -y kali-linux-everything \
 && apt-get clean \
 && rm -rf /var/lib/apt/lists/*

# ---------------------------------------------------------------------------
# 3. 非 Kali 的开发 / 编译工具链
# ---------------------------------------------------------------------------
RUN apt-get update \
 && apt-get install -y --no-install-recommends \
      build-essential cmake ninja-build pkg-config gdb gdbserver strace ltrace \
      patchelf upx-ucl binutils \
      python3-pip python3-venv python3-dev python3-setuptools pipx \
      golang rust-all cargo \
      nodejs npm yarnpkg \
      default-jdk ruby-full ruby-dev php-cli lua5.4 mono-devel \
      libffi-dev libssl-dev zlib1g-dev \
      git git-lfs subversion mercurial \
      neovim vim git-extras tmux zsh zsh-autosuggestions zsh-syntax-highlighting \
      jq yq ripgrep fd-find silversearcher-ag htop btop ncdu \
      httpie iperf3 mtr-tiny dnsutils \
 && apt-get clean \
 && rm -rf /var/lib/apt/lists/*

# ---------------------------------------------------------------------------
# 4. XFCE 桌面
# ---------------------------------------------------------------------------
RUN apt-get update \
 && apt-get install -y --no-install-recommends \
      kali-desktop-xfce \
      xfce4 xfce4-goodies xfce4-terminal \
      xorg x11-xkb-utils x11-utils x11-xserver-utils \
      dbus-x11 at-spi2-core \
      thunar thunar-volman mousepad \
      xfce4-screensaver xfce4-power-manager \
      pavucontrol pulseaudio \
      xarchiver file-roller \
      tango-icon-theme adwaita-icon-theme \
 && apt-get clean \
 && rm -rf /var/lib/apt/lists/*

# ---------------------------------------------------------------------------
# 5. 中文字体 + 中文环境 + fcitx5 输入法
# ---------------------------------------------------------------------------
RUN apt-get update \
 && apt-get install -y --no-install-recommends \
      locales locales-all \
      fonts-noto-cjk fonts-noto-cjk-extra \
      fonts-wqy-microhei fonts-wqy-zenhei \
      fonts-noto-color-emoji \
      fcitx5 fcitx5-chinese-addons fcitx5-config-qt \
      fcitx5-frontend-gtk2 fcitx5-frontend-gtk3 fcitx5-frontend-gtk4 \
      fcitx5-frontend-qt5 \
      im-config \
      libqt5gui5 libqt5qml5 \
 && sed -i \
      -e 's/^# *en_US.UTF-8 UTF-8/en_US.UTF-8 UTF-8/' \
      -e 's/^# *zh_CN.UTF-8 UTF-8/zh_CN.UTF-8 UTF-8/' \
      /etc/locale.gen \
 && locale-gen \
 && mkdir -p /etc/X11/xinit \
 && printf 'run_im fcitx5\n' > /etc/X11/xinit/xinputrc \
 && apt-get clean \
 && rm -rf /var/lib/apt/lists/*

# fcitx5 的会话级环境变量：VNC 会话与 docker exec 都要吃到
ENV GTK_IM_MODULE=fcitx \
    QT_IM_MODULE=fcitx \
    XMODIFIERS=@im=fcitx \
    SDL_IM_MODULE=fcitx \
    GLFW_IM_MODULE=ibus

# s6 服务读取的默认值（可在 docker run / compose 覆盖）
ENV VNC_DISPLAY=:1 \
    VNC_RESOLUTION=1920x1080 \
    VNC_DEPTH=24 \
    VNC_PASSWORD=kali \
    VNC_PORT=5901 \
    NOVNC_PORT=6080 \
    NOVNC_LISTEN=0.0.0.0

# ---------------------------------------------------------------------------
# 6. noVNC + WebSockify + TigerVNC 服务端
# ---------------------------------------------------------------------------
RUN apt-get update \
 && apt-get install -y --no-install-recommends \
      novnc websockify \
      tigervnc-standalone-server tigervnc-common tigervnc-tools \
      net-tools procps \
 && apt-get clean \
 && rm -rf /var/lib/apt/lists/*

# ---------------------------------------------------------------------------
# 6b. Caddy（官方 stable apt 仓库，始终取最新稳定版）
#     用于把容器内各 127.0.0.1 端口的 web 服务按路径反代出去。
# ---------------------------------------------------------------------------
RUN apt-get update \
 && apt-get install -y --no-install-recommends curl ca-certificates \
 && printf 'deb [trusted=yes] https://dl.cloudsmith.io/public/caddy/stable/deb/debian any-version main\n' \
      > /etc/apt/sources.list.d/caddy-stable.list \
 && apt-get update \
 && apt-get install -y caddy \
 && caddy version > /etc/caddy-version \
 && mkdir -p /var/log/caddy /etc/caddy/conf.d \
 && apt-get clean \
 && rm -rf /var/lib/apt/lists/*

# ---------------------------------------------------------------------------
# 6c. GPU 用户态（驱动在宿主，容器只装用户态库）
#     宿主侧需要：NVIDIA 驱动 + nvidia-container-toolkit。
#     运行时由 toolkit 注入 libcuda / nvidia-smi / OpenCL ICD，
#     所以镜像里不装 nvidia 驱动本体，避免与宿主驱动版本冲突。
#     注意：Debian/Kali 的 nvidia-cuda-toolkit 已于 2026-09-28 从
#     kali-rolling 移除，故 CUDA 工具链改走 NVIDIA 官方 apt 仓库。
# ---------------------------------------------------------------------------
ARG CUDA_REPO_ARCH=debian12/x86_64
# 钉死 CUDA 12.9：12.x 末代，驱动门槛低（>=525），且保留对
# Maxwell/Pascal/Volta（compute_50+）的支持；CUDA 13 已砍掉这些卡。
ARG CUDA_TOOLKIT_PKG=cuda-toolkit-12-9

RUN set -eu \
 && apt-get update \
 && apt-get install -y --no-install-recommends curl ca-certificates gnupg \
 && curl -fsSL -o /tmp/cuda-keyring.deb \
      "https://developer.download.nvidia.com/compute/cuda/repos/${CUDA_REPO_ARCH}/cuda-keyring_1.1-1_all.deb" \
 && dpkg -i /tmp/cuda-keyring.deb \
 && rm -f /tmp/cuda-keyring.deb \
 && rm -f /etc/apt/sources.list.d/cuda*.list \
 && printf 'deb [trusted=yes] https://developer.download.nvidia.com/compute/cuda/repos/%s /\n' \
      "${CUDA_REPO_ARCH}" > /etc/apt/sources.list.d/cuda.list \
 && apt-get update \
 && apt-get install -y --no-install-recommends \
      "${CUDA_TOOLKIT_PKG}" \
      clinfo ocl-icd-libopencl1 \
      pciutils \
 && /usr/local/cuda/bin/nvcc --version > /etc/cuda-version \
 && apt-get clean \
 && rm -rf /var/lib/apt/lists/*

# toolkit 读取这两个变量决定注入哪些 GPU 与哪些驱动能力。
# 默认只有 utility,compute；这里显式补上 graphics/video/display，
# 让 XFCE 桌面与编解码也能走 GPU。
ENV NVIDIA_VISIBLE_DEVICES=all \
    NVIDIA_DRIVER_CAPABILITIES=compute,utility,graphics,video,display \
    PATH=/usr/local/cuda/bin:$PATH \
    LD_LIBRARY_PATH=/usr/local/cuda/lib64:${LD_LIBRARY_PATH:-}

# login shell 会 source /etc/profile 重置 PATH，ENV 不够，补 profile.d
RUN printf '%s\n' \
      'export PATH=/usr/local/cuda/bin:$PATH' \
      'export LD_LIBRARY_PATH=/usr/local/cuda/lib64:$LD_LIBRARY_PATH' \
      > /etc/profile.d/99-cuda.sh \
 && chmod 644 /etc/profile.d/99-cuda.sh

# ---------------------------------------------------------------------------
# 6d. GUI 自动化 / 截屏 / 输入工具
#     xdotool/wmctrl/scrot/xinput 供会话内自动化与截屏；
#     ffmpeg + python3-pyautogui 供录制与 Python GUI 自动化。
# ---------------------------------------------------------------------------
RUN apt-get update \
 && apt-get install -y --no-install-recommends \
      xdotool wmctrl scrot xinput ffmpeg python3-pyautogui \
 && apt-get clean \
 && rm -rf /var/lib/apt/lists/*

# ---------------------------------------------------------------------------
# 7. 入口脚本与 VNC 会话启动脚本
# ---------------------------------------------------------------------------
COPY xstartup  /etc/X11/xstartup
COPY Caddyfile /etc/caddy/Caddyfile
COPY conf.d/   /etc/caddy/conf.d/
COPY s6/       /etc/s6-overlay/s6-rc.d/
COPY s6-user/ /etc/s6-overlay/user-bundles.d/user/
RUN rm -rf /etc/s6-overlay/s6-rc.d/user \
 && chmod +x /etc/X11/xstartup \
 && chmod +x /etc/s6-overlay/s6-rc.d/*/run

# Metasploit 需要的数据库
RUN apt-get update \
 && apt-get install -y --no-install-recommends postgresql postgresql-contrib \
 && apt-get clean \
 && rm -rf /var/lib/apt/lists/*

# ---------------------------------------------------------------------------
# 8. 非 root 默认用户 kali + 免密 sudo + sshd 配置
# ---------------------------------------------------------------------------
RUN set -eu \
 && useradd -m -s /bin/bash kali \
 && echo 'kali:kali' | chpasswd \
 && usermod -aG sudo kali \
 && echo 'kali ALL=(ALL) NOPASSWD:ALL' > /etc/sudoers.d/90-kali \
 && chmod 440 /etc/sudoers.d/90-kali \
 && mkdir -p /etc/ssh/sshd_config.d \
 && printf '%s\n' \
      'PermitRootLogin no' \
      'PasswordAuthentication yes' \
      'KbdInteractiveAuthentication no' \
      'UsePAM yes' \
      > /etc/ssh/sshd_config.d/50-kali-lab.conf

# ---------------------------------------------------------------------------
# 8b. 中文 locale 与 GUI/输入法环境变量固化
#     - /etc/locale.conf + /etc/default/locale：系统级 zh_CN.UTF-8
#     - /etc/environment + /etc/profile.d/zz-gui-env.sh：DISPLAY/输入法变量，
#       经 BASH_ENV 与各 .bashrc 加载，docker exec 进去也生效
#     - user-dirs.locale 预写 zh_CN，跳过 xdg-user-dirs 首次弹窗
# ---------------------------------------------------------------------------
RUN set -eu \
 && printf '%s\n' 'LANG=zh_CN.UTF-8' 'LC_ALL=zh_CN.UTF-8' > /etc/locale.conf \
 && cat >> /etc/environment <<'EOF'
DISPLAY=:1
LANG=zh_CN.UTF-8
LC_ALL=zh_CN.UTF-8
XMODIFIERS=@im=fcitx
GTK_IM_MODULE=fcitx
QT_IM_MODULE=fcitx
SDL_IM_MODULE=fcitx
BASH_ENV=/etc/profile.d/zz-gui-env.sh
EOF \
 && printf '%s\n' \
      'export DISPLAY=:1' \
      'export LANG=zh_CN.UTF-8' \
      'export LC_ALL=zh_CN.UTF-8' \
      'export XMODIFIERS=@im=fcitx' \
      'export GTK_IM_MODULE=fcitx' \
      'export QT_IM_MODULE=fcitx' \
      'export SDL_IM_MODULE=fcitx' \
      > /etc/profile.d/zz-gui-env.sh \
 && chmod 644 /etc/profile.d/zz-gui-env.sh \
 && for rc in /etc/bash.bashrc /root/.bashrc /home/kali/.bashrc /etc/skel/.bashrc; do \
      printf '%s\n' '[ -f /etc/profile.d/zz-gui-env.sh ] && . /etc/profile.d/zz-gui-env.sh' >> "$rc"; \
    done \
 && mkdir -p /root/.config \
 && printf 'zh_CN' > /root/.config/user-dirs.locale

# ---------------------------------------------------------------------------
# 9. 字库解压与文件索引
# ---------------------------------------------------------------------------
RUN gunzip -c /usr/share/wordlists/rockyou.txt.gz > /usr/share/wordlists/rockyou.txt 2>/dev/null || true \
 && updatedb || true

WORKDIR /workspace

EXPOSE 22 5901 80 443

ENTRYPOINT ["/init"]
CMD ["sleep", "infinity"]