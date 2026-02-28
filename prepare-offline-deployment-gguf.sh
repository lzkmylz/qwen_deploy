#!/bin/bash
# Qwen 3.5 + Claude Code + 开发工具 离线部署打包脚本 (GGUF 版本)
# 使用 llama.cpp 替代 vLLM，体积更小，部署更简单
# 支持 256K 上下文和 thinking 模式
# 包含 Java、Rust、Git、VS Code 开发环境
# 支持双模型切换: Qwen3.5-27B + Qwen3.5-35B-A3B

set -e

# 颜色输出
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m' # No Color

# 配置
DEPLOY_DIR="${HOME}/qwen-deploy-offline"

# 模型配置 - 支持双模型切换
MODEL_27B_REPO="unsloth/Qwen3.5-27B-GGUF"
MODEL_27B_QUANT="Q4_K_M"

MODEL_35B_REPO="unsloth/Qwen3.5-35B-A3B-GGUF"
MODEL_35B_QUANT="Q4_K_M"  # 35B-A3B 使用 Q4_K_M，也可选用 UD-Q4_K_XL

NODE_VERSION="20.11.0"
CONTEXT_SIZE="262144"  # 256K 上下文
MAVEN_VERSION="3.9.6"
RUST_VERSION="stable"

echo -e "${GREEN}========================================${NC}"
echo -e "${GREEN}  Qwen 3.5 + Claude Code + 开发工具 离线部署打包工具${NC}"
echo -e "${GREEN}  (GGUF + llama.cpp + 256K 上下文 + 双模型)${NC}"
echo -e "${GREEN}========================================${NC}"
echo ""

# 创建工作目录
echo -e "${YELLOW}[1/12] 创建工作目录...${NC}"
mkdir -p "${DEPLOY_DIR}"
cd "${DEPLOY_DIR}"
mkdir -p 4090-server/models workstation/claude-binary skills
mkdir -p workstation/{java,git,vscode,dev-tools}
echo -e "${GREEN}✓ 工作目录创建完成: ${DEPLOY_DIR}${NC}"
echo ""

# 1. 下载模型文件 - 27B
echo -e "${YELLOW}[2/12] 下载 Qwen3.5-27B-GGUF 模型...${NC}"
echo "模型: ${MODEL_27B_REPO}"
echo "量化: ${MODEL_27B_QUANT}"
echo "大小: ~16.7GB"
echo ""

if command -v huggingface-cli &> /dev/null; then
    huggingface-cli download "${MODEL_27B_REPO}" \
        --include "*${MODEL_27B_QUANT}.gguf" \
        --local-dir "${DEPLOY_DIR}/4090-server/models/qwen3.5-27b-gguf" \
        --local-dir-use-symlinks False
    echo -e "${GREEN}✓ 27B 模型下载完成${NC}"
else
    echo -e "${RED}✗ huggingface-cli 未安装${NC}"
    echo "请先安装: pip install huggingface-hub"
    exit 1
fi
echo ""

# 1b. 下载模型文件 - 35B-A3B
echo -e "${YELLOW}[3/12] 下载 Qwen3.5-35B-A3B-GGUF 模型...${NC}"
echo "模型: ${MODEL_35B_REPO}"
echo "量化: ${MODEL_35B_QUANT}"
echo "大小: ~22GB (MoE架构，35B总参数，3B激活)"
echo ""

if command -v huggingface-cli &> /dev/null; then
    huggingface-cli download "${MODEL_35B_REPO}" \
        --include "*${MODEL_35B_QUANT}.gguf" \
        --local-dir "${DEPLOY_DIR}/4090-server/models/qwen3.5-35b-a3b-gguf" \
        --local-dir-use-symlinks False
    echo -e "${GREEN}✓ 35B-A3B 模型下载完成${NC}"
else
    echo -e "${RED}✗ huggingface-cli 未安装${NC}"
    exit 1
fi
echo ""

# 2b. 下载 Docker 环境安装包（Windows 4090 服务器）
echo -e "${YELLOW}[4/12] 下载 Docker 环境安装包...${NC}"

mkdir -p "${DEPLOY_DIR}/4090-server/docker-setup"
cd "${DEPLOY_DIR}/4090-server/docker-setup"

echo "下载 Docker Desktop for Windows..."
curl -L -o DockerDesktopInstaller.exe \
    "https://desktop.docker.com/win/main/amd64/Docker%20Desktop%20Installer.exe" \
    || echo "警告: Docker Desktop 下载失败，请手动下载"

echo "下载 WSL2 Linux 内核更新包..."
curl -L -o wsl2-linux-kernel-x64.msi \
    "https://wslstorestorage.blob.core.windows.net/wslblob/wsl2-linux-kernel-x64.msi" \
    || echo "警告: WSL2 内核更新包下载失败"

echo "下载 NVIDIA Container Toolkit..."
# NVIDIA Container Toolkit 用于 Docker 中访问 GPU
curl -L -o nvidia-container-toolkit.exe \
    "https://github.com/NVIDIA/nvidia-container-toolkit/releases/latest/download/nvidia-container-toolkit-installer.exe" \
    || echo "警告: NVIDIA Container Toolkit 下载失败"

# 创建 Windows Docker 安装指南
cat > "${DEPLOY_DIR}/4090-server/docker-setup/DOCKER-INSTALL.md" << 'EOF'
# Windows Docker 环境离线安装指南

## 安装步骤

### 1. 安装 WSL2（Windows Subsystem for Linux）

以管理员身份打开 PowerShell，运行：

```powershell
# 启用 WSL
wsl --install

# 安装 WSL2 Linux 内核更新包
# 双击运行 wsl2-linux-kernel-x64.msi
```

重启计算机。

### 2. 安装 Docker Desktop

1. 双击运行 `DockerDesktopInstaller.exe`
2. 按向导完成安装
3. 在设置中启用 WSL2 后端

### 3. 安装 NVIDIA Container Toolkit

1. 双击运行 `nvidia-container-toolkit.exe`
2. 或使用 PowerShell（管理员）：
   ```powershell
   .\nvidia-container-toolkit.exe /S
   ```

### 4. 配置 NVIDIA Docker Runtime

编辑 Docker Desktop 设置：
1. 打开 Docker Desktop
2. 设置 (Settings) -> Docker Engine
3. 添加以下配置：

```json
{
  "runtimes": {
    "nvidia": {
      "path": "nvidia-container-runtime",
      "runtimeArgs": []
    }
  }
}
```

4. 点击 "Apply & Restart"

### 5. 验证安装

```powershell
# 检查 Docker
docker --version

# 检查 NVIDIA 运行时
docker run --rm --runtime=nvidia nvidia/cuda:11.8.0-base-ubuntu22.04 nvidia-smi
```

## 离线环境注意事项

- 确保 Windows 版本支持 WSL2（Windows 10 版本 2004 及以上，或 Windows 11）
- 确保已安装 NVIDIA 显卡驱动
- Docker Desktop 安装后需要联网激活（首次启动），或使用离线许可证

## 常见问题

### 问题1: WSL2 安装失败
**解决**: 确保虚拟化已在 BIOS 中启用

### 问题2: GPU 无法访问
**解决**:
1. 确认 NVIDIA 驱动已安装
2. 确认 NVIDIA Container Toolkit 已正确安装
3. 检查 Docker Desktop 设置中是否启用了 WSL2 集成

### 问题3: 镜像加载失败
**解决**:
```powershell
# 手动加载镜像
docker load -i llama-cpp.tar.gz
docker load -i litellm.tar.gz
```
EOF

echo -e "${GREEN}✓ Docker 环境安装包准备完成${NC}"
echo ""

# 2c. 拉取并导出 Docker 镜像
echo -e "${YELLOW}[5/12] 拉取并导出 Docker 镜像...${NC}"

echo "拉取 llama.cpp 镜像 (轻量级)..."
docker pull ghcr.io/ggerganov/llama.cpp:server-cuda

echo "拉取 LiteLLM 镜像..."
docker pull ghcr.io/berriai/litellm:latest

echo "导出镜像..."
docker save ghcr.io/ggerganov/llama.cpp:server-cuda | gzip > "${DEPLOY_DIR}/4090-server/llama-cpp.tar.gz"
docker save ghcr.io/berriai/litellm:latest | gzip > "${DEPLOY_DIR}/4090-server/litellm.tar.gz"

echo -e "${GREEN}✓ Docker 镜像导出完成${NC}"
echo "  llama-cpp.tar.gz: $(du -h ${DEPLOY_DIR}/4090-server/llama-cpp.tar.gz | cut -f1)"
echo "  litellm.tar.gz: $(du -h ${DEPLOY_DIR}/4090-server/litellm.tar.gz | cut -f1)"
echo ""

# 3. 生成 Docker Compose 配置 - 支持双模型切换
echo -e "${YELLOW}[6/12] 生成 Docker Compose 配置...${NC}"

cat > "${DEPLOY_DIR}/4090-server/docker-compose.yml" << EOF
version: "3.8"

# ============================================
# Qwen3.5 双模型配置 (27B Dense + 35B-A3B MoE)
# 默认启用 27B，如需切换请取消注释对应服务
# ============================================

services:
  # ---- 模型 1: Qwen3.5-27B (Dense, 推荐) ----
  # 特点: 16.7GB, 4090上速度更快
  llama-server-27b:
    image: ghcr.io/ggerganov/llama.cpp:server-cuda
    container_name: qwen-llama-server
    runtime: nvidia
    environment:
      - CUDA_VISIBLE_DEVICES=0
      - GGML_CUDA_NO_PINNED=1
    volumes:
      - ./models/qwen3.5-27b-gguf:/models:ro
    command: >
      -m /models/Qwen3.5-27B-${MODEL_27B_QUANT}.gguf
      --host 0.0.0.0
      --port 8080
      -c ${CONTEXT_SIZE}
      -n 4096
      --parallel 1
      --cont-batching
      --metrics
    ports:
      - "127.0.0.1:8080:8080"
    ipc: host
    restart: unless-stopped

  # ---- 模型 2: Qwen3.5-35B-A3B (MoE) ----
  # 特点: 22GB, MoE架构推理成本低
  # 如需启用:
  # 1. 注释掉上面的 llama-server-27b
  # 2. 取消注释下面的 llama-server-35b
  # 3. 修改 litellm-config.yaml 中的 api_base
  #
  # llama-server-35b:
  #   image: ghcr.io/ggerganov/llama.cpp:server-cuda
  #   container_name: qwen-llama-server
  #   runtime: nvidia
  #   environment:
  #     - CUDA_VISIBLE_DEVICES=0
  #     - GGML_CUDA_NO_PINNED=1
  #   volumes:
  #     - ./models/qwen3.5-35b-a3b-gguf:/models:ro
  #   command: >
  #     -m /models/Qwen3.5-35B-A3B-${MODEL_35B_QUANT}.gguf
  #     --host 0.0.0.0
  #     --port 8080
  #     -c ${CONTEXT_SIZE}
  #     -n 4096
  #     --parallel 1
  #     --cont-batching
  #     --metrics
  #   ports:
  #     - "127.0.0.1:8080:8080"
  #   ipc: host
  #   restart: unless-stopped

  litellm:
    image: ghcr.io/berriai/litellm:latest
    container_name: qwen-litellm
    environment:
      - LITELLM_PROXY_CONFIG=/config/config.yaml
    volumes:
      - ./litellm-config.yaml:/config/config.yaml:ro
    ports:
      - "0.0.0.0:4000:4000"
    depends_on:
      - llama-server-27b
    restart: unless-stopped
EOF

cat > "${DEPLOY_DIR}/4090-server/litellm-config-27b.yaml" << 'EOF'
# Qwen3.5-27B 配置文件 (Dense模型)
model_list:
  - model_name: claude-opus-4-6
    litellm_params:
      model: openai/qwen3.5-27b
      api_base: http://llama-server-27b:8080/v1
      api_key: dummy
      extra_body:
        chat_template_kwargs:
          enable_thinking: true

general_settings:
  master_key: sk-litellm-local
EOF

cat > "${DEPLOY_DIR}/4090-server/litellm-config-35b.yaml" << 'EOF'
# Qwen3.5-35B-A3B 配置文件 (MoE模型)
model_list:
  - model_name: claude-opus-4-6
    litellm_params:
      model: openai/qwen3.5-35b-a3b
      api_base: http://llama-server-35b:8080/v1
      api_key: dummy
      extra_body:
        chat_template_kwargs:
          enable_thinking: true

general_settings:
  master_key: sk-litellm-local
EOF

# 默认使用 27B 配置
cp "${DEPLOY_DIR}/4090-server/litellm-config-27b.yaml" "${DEPLOY_DIR}/4090-server/litellm-config.yaml"

cat > "${DEPLOY_DIR}/4090-server/switch-model.sh" << 'EOF'
#!/bin/bash
# 模型切换脚本

usage() {
    echo "用法: $0 [27b|35b]"
    echo ""
    echo "选项:"
    echo "  27b  - 切换到 Qwen3.5-27B (Dense, 更快)"
    echo "  35b  - 切换到 Qwen3.5-35B-A3B (MoE, 更大)"
    echo ""
    echo "当前配置:"
    if grep -q "llama-server-27b" docker-compose.yml | grep -v "^#" | grep -q "llama-server-27b:"; then
        echo "  当前: Qwen3.5-27B"
    elif grep -q "llama-server-35b" docker-compose.yml | grep -v "^#" | grep -q "llama-server-35b:"; then
        echo "  当前: Qwen3.5-35B-A3B"
    else
        echo "  当前: 未知"
    fi
    exit 1
}

if [ $# -ne 1 ]; then
    usage
fi

MODEL=$1

case $MODEL in
    27b|27B)
        echo "切换到 Qwen3.5-27B..."
        # 启用 27b，注释 35b
        sed -i 's/^  llama-server-27b:/  llama-server-27b:/' docker-compose.yml
        sed -i 's/^  # llama-server-35b:/  # llama-server-35b:/' docker-compose.yml
        # 更新 litellm 依赖
        sed -i 's/depends_on:/depends_on:/' docker-compose.yml
        sed -i 's/      - llama-server-27b/      - llama-server-27b/' docker-compose.yml
        # 复制配置
        cp litellm-config-27b.yaml litellm-config.yaml
        echo "✓ 已切换到 27B 模型"
        echo "  大小: ~16.7GB, Dense架构"
        ;;
    35b|35B)
        echo "切换到 Qwen3.5-35B-A3B..."
        # 注释 27b，启用 35b
        sed -i 's/^  llama-server-27b:/  # llama-server-27b:/' docker-compose.yml
        sed -i 's/^  # llama-server-35b:/  llama-server-35b:/' docker-compose.yml
        # 更新 litellm 依赖
        sed -i 's/      - llama-server-27b/      - llama-server-35b/' docker-compose.yml
        # 复制配置
        cp litellm-config-35b.yaml litellm-config.yaml
        echo "✓ 已切换到 35B-A3B 模型"
        echo "  大小: ~22GB, MoE架构(35B总参/3B激活)"
        ;;
    *)
        echo "错误: 未知模型 $MODEL"
        usage
        ;;
esac

echo ""
echo "重启服务生效:"
echo "  docker-compose down && docker-compose up -d"
EOF

cat > "${DEPLOY_DIR}/4090-server/start-services.sh" << 'EOF'
#!/bin/bash
# 在 4090 服务器上运行此脚本启动服务

echo "加载 Docker 镜像..."
gunzip -c llama-cpp.tar.gz | docker load
gunzip -c litellm.tar.gz | docker load

echo "启动服务..."
docker-compose up -d

echo "服务状态:"
docker-compose ps

echo ""
echo "当前模型:"
if grep -q "llama-server-27b:" docker-compose.yml | grep -v "^#"; then
    echo "  Qwen3.5-27B (Dense)"
elif grep -q "llama-server-35b:" docker-compose.yml | grep -v "^#"; then
    echo "  Qwen3.5-35B-A3B (MoE)"
fi

echo ""
echo "切换模型: ./switch-model.sh [27b|35b]"
echo "查看日志 (按 Ctrl+C 退出): docker-compose logs -f"
EOF

chmod +x "${DEPLOY_DIR}/4090-server/start-services.sh"
chmod +x "${DEPLOY_DIR}/4090-server/switch-model.sh"

echo -e "${GREEN}✓ Docker 配置生成完成${NC}"
echo "  默认模型: Qwen3.5-27B"
echo "  支持切换: Qwen3.5-35B-A3B"
echo "  切换脚本: ./switch-model.sh"
echo "  上下文: ${CONTEXT_SIZE} tokens (256K)"
echo ""

# 4. 下载 Java 开发环境
echo -e "${YELLOW}[7/12] 下载 Java 开发环境 (OpenJDK 8 + Maven)...${NC}"

cd "${DEPLOY_DIR}/workstation/java"

echo "下载 OpenJDK 8 (Eclipse Temurin)..."
curl -L -o OpenJDK8U-jdk_x64_windows_hotspot_8u392b08.zip \
    "https://github.com/adoptium/temurin8-binaries/releases/download/jdk8u392-b08/OpenJDK8U-jdk_x64_windows_hotspot_8u392b08.zip" \
    || echo "警告: OpenJDK 8 下载失败，请手动下载"

echo "下载 Maven ${MAVEN_VERSION}..."
curl -L -o apache-maven-${MAVEN_VERSION}-bin.zip \
    "https://dlcdn.apache.org/maven/maven-3/${MAVEN_VERSION}/binaries/apache-maven-${MAVEN_VERSION}-bin.zip" \
    || echo "警告: Maven 下载失败，请手动下载"

# 创建环境配置脚本
cat > "${DEPLOY_DIR}/workstation/java/setup-java.bat" << '@EOF'
@echo off
REM Java 环境配置脚本
REM 在离线机器上运行此脚本设置环境变量

setx JAVA_HOME "%~dp0jdk8"
setx MAVEN_HOME "%~dp0maven"
setx PATH "%JAVA_HOME%\bin;%MAVEN_HOME%\bin;%PATH%"

echo Java 环境变量已设置！
echo 请重新打开命令行窗口使配置生效。
'@EOF

echo -e "${GREEN}✓ Java 开发环境准备完成${NC}"
echo ""

# 5. 下载 Rust 交叉编译环境
echo -e "${YELLOW}[8/12] 下载 Rust 交叉编译环境...${NC}"

cd "${DEPLOY_DIR}/workstation/dev-tools"

echo "下载 rustup-init..."
curl -L -o rustup-init.exe \
    "https://win.rustup.rs/x86_64" \
    || echo "警告: rustup-init 下载失败"

# 创建 Rust 安装和配置脚本
cat > "${DEPLOY_DIR}/workstation/dev-tools/install-rust.bat" << '@EOF'
@echo off
REM Rust 离线安装脚本

echo 安装 Rust 工具链...
rustup-init.exe -y --default-toolchain stable

echo 添加 ARM Linux musl 目标...
rustup target add aarch64-unknown-linux-musl

echo Rust 安装完成！
echo 请重新打开命令行窗口。
'@EOF

# 创建交叉编译说明
cat > "${DEPLOY_DIR}/workstation/dev-tools/RUST-BUILD.md" << 'EOF'
# Rust 交叉编译指南 (Windows -> 麒麟 V10 ARM)

## 1. 安装 Rust

在有网络的机器上运行 `install-rust.bat`，或按以下步骤手动安装：

```batch
rustup-init.exe -y --default-toolchain stable
rustup target add aarch64-unknown-linux-musl
```

## 2. 配置 musl 交叉编译工具链

下载 `aarch64-linux-musl-gcc` 工具链并解压到 `C:\musl`：
- 推荐: https://github.com/messense/AArch64-Musl-Toolchain/releases

设置环境变量：
```batch
setx CARGO_TARGET_AARCH64_UNKNOWN_LINUX_MUSL_LINKER C:\musl\bin\aarch64-linux-musl-gcc
```

## 3. 编译 Rust 项目

```batch
cargo build --target aarch64-unknown-linux-musl --release
```

编译结果在 `target/aarch64-unknown-linux-musl/release/` 目录下。

## 4. 部署到麒麟 V10

```bash
# 在麒麟服务器上
scp your-app user@kylin-server:/usr/local/bin/
ssh user@kylin-server /usr/local/bin/your-app
```

由于使用 musl 静态链接，无需在服务器上安装任何依赖。
EOF

echo -e "${GREEN}✓ Rust 交叉编译环境准备完成${NC}"
echo ""

# 6. 下载 Git
echo -e "${YELLOW}[9/12] 下载 Git for Windows...${NC}"

cd "${DEPLOY_DIR}/workstation/git"

echo "下载 Git for Windows (便携版)..."
curl -L -o PortableGit-2.43.0-64-bit.7z.exe \
    "https://github.com/git-for-windows/git/releases/download/v2.43.0.windows.1/PortableGit-2.43.0-64-bit.7z.exe" \
    || echo "警告: Git 下载失败，请手动下载"

# 创建 Git 配置脚本
cat > "${DEPLOY_DIR}/workstation/git/setup-git.bat" << '@EOF'
@echo off
REM Git 环境配置脚本

echo 解压 Git...
PortableGit-2.43.0-64-bit.7z.exe -o"%~dp0PortableGit" -y

setx PATH "%~dp0PortableGit\cmd;%~dp0PortableGit\bin;%PATH%"

echo Git 安装完成！
echo 请重新打开命令行窗口。
'@EOF

echo -e "${GREEN}✓ Git 准备完成${NC}"
echo ""

# 7. 下载 VS Code + 插件
echo -e "${YELLOW}[10/12] 下载 VS Code 及插件...${NC}"

cd "${DEPLOY_DIR}/workstation/vscode"

echo "下载 VS Code (Windows x64)..."
curl -L -o VSCodeSetup-x64.exe \
    "https://update.code.visualstudio.com/latest/win32-x64/stable" \
    || echo "警告: VS Code 下载失败"

# 创建插件下载和安装脚本
mkdir -p extensions

cat > "${DEPLOY_DIR}/workstation/vscode/download-extensions.sh" << 'EOF'
#!/bin/bash
# 下载 VS Code 插件 (在有网络的机器上运行)

EXTENSIONS=(
    "rust-lang.rust-analyzer"           # Rust 语言支持
    "vscjava.vscode-java-pack"          # Java Extension Pack
    "vadimcn.vscode-lldb"               # CodeLLDB 调试器
    "tamasfe.even-better-toml"          # TOML 支持
    "serayuzgur.crates"                 # Cargo.toml 依赖管理
    "GitHub.copilot"                    # GitHub Copilot (如有许可)
    "GitHub.copilot-chat"               # Copilot Chat
    "eamodio.gitlens"                   # GitLens
    "oderwat.indent-rainbow"            # 缩进彩虹
    "PKief.material-icon-theme"         # 图标主题
    "zhuangtongfa.material-theme"       # One Dark Pro 主题
)

for ext in "${EXTENSIONS[@]}"; do
    echo "下载 $ext..."
    code --install-extension "$ext" --force || echo "警告: $ext 下载失败"
    # 导出已安装的插件
    code --export "$ext" -o "./extensions/" 2>/dev/null || true
done

echo "插件下载完成！"
EOF

cat > "${DEPLOY_DIR}/workstation/vscode/install-extensions.bat" << '@EOF'
@echo off
REM 离线安装 VS Code 插件

echo 安装 VS Code 插件...
for %%f in (%~dp0extensions\*.vsix) do (
    echo 安装 %%f...
    code --install-extension "%%f" --force
)

echo 插件安装完成！
'@EOF

# 创建 VS Code 离线配置指南
cat > "${DEPLOY_DIR}/workstation/vscode/VSCODE-SETUP.md" << 'EOF'
# VS Code 离线安装指南

## 1. 安装 VS Code

运行 `VSCodeSetup-x64.exe` 按向导安装。

## 2. 安装插件

### 方式一：通过 VSIX 文件（推荐）

1. 在有网络的机器上运行 `download-extensions.sh` 下载插件
2. 将 `extensions/` 目录复制到离线机器
3. 在离线机器上运行 `install-extensions.bat`

### 方式二：手动下载 VSIX

访问 https://marketplace.visualstudio.com/vscode，搜索插件，点击 "Download Extension" 下载 .vsix 文件，然后：

```batch
code --install-extension xxx.vsix
```

## 3. 推荐插件列表

| 插件 | 用途 |
|-----|------|
| rust-lang.rust-analyzer | Rust 语言支持、代码补全 |
| vscjava.vscode-java-pack | Java 支持、Maven、调试 |
| vadimcn.vscode-lldb | Rust 调试 |
| tamasfe.even-better-toml | Cargo.toml 高亮 |
| serayuzgur.crates | Cargo 依赖版本管理 |
| eamodio.gitlens | Git 增强 |

## 4. 配置代理（连接本地 Qwen）

在 VS Code 中安装 Claude Code 扩展（如有），或使用 Claude CLI。
EOF

echo -e "${GREEN}✓ VS Code 及插件准备完成${NC}"
echo ""

# 8. 下载 Claude Code 独立二进制
echo -e "${YELLOW}[11/12] 下载 Claude Code 独立二进制...${NC}"

cd "${DEPLOY_DIR}/workstation/claude-binary"

echo "下载 Claude Code for Linux x64..."
curl -L -o claude-linux-x64.tar.gz \
    "https://github.com/anthropics/claude-code/releases/latest/download/claude-linux-x64.tar.gz" \
    || echo "警告: Linux 二进制下载失败"

echo "下载 Claude Code for macOS ARM64..."
curl -L -o claude-macos-arm64.tar.gz \
    "https://github.com/anthropics/claude-code/releases/latest/download/claude-macos-arm64.tar.gz" \
    || echo "警告: macOS ARM64 二进制下载失败"

echo "下载 Claude Code for macOS x64..."
curl -L -o claude-macos-x64.tar.gz \
    "https://github.com/anthropics/claude-code/releases/latest/download/claude-macos-x64.tar.gz" \
    || echo "警告: macOS x64 二进制下载失败"

echo "下载 Claude Code for Windows x64..."
curl -L -o claude-windows-x64.zip \
    "https://github.com/anthropics/claude-code/releases/latest/download/claude-windows-x64.zip" \
    || echo "警告: Windows 二进制下载失败"

# 解压 Linux 版本作为默认
echo "解压 Linux 版本..."
tar -xzf claude-linux-x64.tar.gz -C "${DEPLOY_DIR}/workstation/claude-binary/" 2>/dev/null || true

# 创建二进制方式启动脚本
cat > "${DEPLOY_DIR}/workstation/claude-linux-binary.sh" << 'EOF'
#!/bin/bash
# Claude Code 启动脚本 (Linux, 二进制方式)
# 使用前请修改 <4090-IP> 为你的 4090 服务器 IP

export ANTHROPIC_API_KEY="sk-litellm-local"
export ANTHROPIC_API_BASE="http://<4090-IP>:4000"

$(dirname "$0")/claude-binary/claude "$@"
EOF

cat > "${DEPLOY_DIR}/workstation/claude-macos-binary.sh" << 'EOF'
#!/bin/bash
# Claude Code 启动脚本 (macOS, 二进制方式)
# 使用前请修改 <4090-IP> 为你的 4090 服务器 IP

export ANTHROPIC_API_KEY="sk-litellm-local"
export ANTHROPIC_API_BASE="http://<4090-IP>:4000"

$(dirname "$0")/claude-binary/claude "$@"
EOF

cat > "${DEPLOY_DIR}/workstation/claude-windows-binary.bat" << '@EOF'
@echo off
REM Claude Code 启动脚本 (Windows, 二进制方式)
REM 使用前请修改 <4090-IP> 为你的 4090 服务器 IP

set "ANTHROPIC_API_KEY=sk-litellm-local"
set "ANTHROPIC_API_BASE=http://<4090-IP>:4000"

%~dp0claude-binary\claude.exe %*
'@EOF

chmod +x "${DEPLOY_DIR}/workstation/claude-linux-binary.sh"
chmod +x "${DEPLOY_DIR}/workstation/claude-macos-binary.sh"

echo -e "${GREEN}✓ Claude Code 独立二进制下载完成${NC}"
echo ""

# 9. 下载 Node.js 便携版
echo -e "${YELLOW}[12/12] 准备 Node.js (备用)...${NC}"

cd "${DEPLOY_DIR}/workstation"

echo "下载 Node.js for Windows..."
curl -L -o "node-v${NODE_VERSION}-win-x64.zip" \
    "https://nodejs.org/dist/v${NODE_VERSION}/node-v${NODE_VERSION}-win-x64.zip" \
    || echo "警告: Node.js 下载失败"

# 创建 npm 方式启动脚本
cat > "${DEPLOY_DIR}/workstation/claude-windows-npm.bat" << '@EOF'
@echo off
REM Claude Code 启动脚本 (Windows, npm 方式)
REM 使用前请修改 <4090-IP> 为你的 4090 服务器 IP

set "NODE_DIR=%~dp0node-win"
set "PATH=%NODE_DIR%;%PATH%"
set "ANTHROPIC_API_KEY=sk-litellm-local"
set "ANTHROPIC_API_BASE=http://<4090-IP>:4000"

claude.cmd
'@EOF

echo -e "${GREEN}✓ Node.js 准备完成${NC}"
echo ""

# 10. 下载所有 Skill
echo -e "${YELLOW}[13/13] 下载 Skills...${NC}"

cd "${DEPLOY_DIR}/skills"

echo "下载 Anthropic 官方 Skills..."
git clone --depth 1 https://github.com/anthropics/skills.git anthropic-skills || echo "警告: anthropic-skills 下载失败"

echo "下载 Everything Claude Code..."
git clone --depth 1 https://github.com/affaan-m/everything-claude-code.git ecc-skills || echo "警告: ecc-skills 下载失败"

echo "下载 Code Review Skill..."
git clone --depth 1 https://github.com/awesome-skills/code-review-skill.git code-review-skill || echo "警告: code-review-skill 下载失败"

echo -e "${GREEN}✓ Skills 下载完成${NC}"
echo ""

# 11. 生成主安装脚本
echo -e "${YELLOW}[额外] 生成 Windows 工作站安装脚本...${NC}"

cat > "${DEPLOY_DIR}/workstation/INSTALL-ALL.bat" << '@EOF'
@echo off
REM Windows 工作站完整安装脚本
REM 在离线机器上运行此脚本配置所有开发环境

echo ========================================
echo   开发环境离线安装工具
echo ========================================
echo.

echo [1/5] 安装 Java 环境...
call java\setup-java.bat

echo.
echo [2/5] 安装 Git...
call git\setup-git.bat

echo.
echo [3/5] 安装 VS Code...
echo 请手动运行 vscode\VSCodeSetup-x64.exe 安装 VS Code
pause

echo.
echo [4/5] 安装 VS Code 插件...
call vscode\install-extensions.bat

echo.
echo [5/5] 安装 Rust (需在有网络时运行)...
echo 如需安装 Rust，请运行 dev-tools\install-rust.bat
echo 注意：Rust 安装需要网络连接或预配置工具链

echo.
echo ========================================
echo   基础环境安装完成！
echo ========================================
echo.
echo 请完成以下手动配置：
echo 1. 安装 VS Code (运行 vscode\VSCodeSetup-x64.exe)
echo 2. 配置 Claude Code 服务器地址 (编辑 claude-windows-binary.bat)
echo 3. 复制 Skills 到 %%USERPROFILE%%\.claude\skills\
echo.
echo Rust 交叉编译配置请参考 dev-tools\RUST-BUILD.md
echo.
pause
'@EOF

echo -e "${GREEN}✓ 安装脚本生成完成${NC}"
echo ""

# 12. 生成部署说明文档
echo -e "${YELLOW}[13/13] 生成部署文档...${NC}"

cat > "${DEPLOY_DIR}/README.md" << EOF
# Qwen 3.5 + Claude Code + 开发工具 离线部署包

使用 llama.cpp + GGUF 格式，支持 256K 上下文和 thinking 模式。
包含完整的 Windows 开发环境（Java、Rust、Git、VS Code）。
支持双模型切换：Qwen3.5-27B (Dense) + Qwen3.5-35B-A3B (MoE)。

## 特性

- ✅ 256K 上下文长度
- ✅ Thinking/Non-thinking 双模式
- ✅ Claude API 兼容 (claude-opus-4-6)
- ✅ Windows 完整开发环境
- ✅ Java 8 + Maven 构建
- ✅ Rust 交叉编译到 ARM Linux (麒麟 V10)
- ✅ VS Code + 常用插件
- ✅ 双模型支持 (27B Dense + 35B-A3B MoE)

## 支持的模型

| 模型 | 总参数 | 激活参数 | Q4 大小 | 4090 性能 | 架构 |
|-----|-------|---------|---------|----------|------|
| **Qwen3.5-27B** (默认) | 27B | 27B | ~16.7GB | ⭐⭐⭐⭐⭐ | Dense |
| **Qwen3.5-35B-A3B** | 35B | 3B | ~22GB | ⭐⭐⭐ | MoE |

**选择建议：**
- **27B**: 速度更快，显存占用低，推荐日常使用
- **35B-A3B**: 总参数更大，MoE架构，适合需要更大模型能力的场景

**注意：** 两个模型无法同时加载（4090 24GB 显存限制），需手动切换。

## 目录结构

\`\`\`
qwen-deploy-offline/
├── 4090-server/              # 放到 4090 GPU 服务器
│   ├── models/
│   │   ├── qwen3.5-27b-gguf/    # Qwen3.5-27B GGUF (~16.7GB)
│   │   └── qwen3.5-35b-a3b-gguf/ # Qwen3.5-35B-A3B GGUF (~22GB)
│   ├── llama-cpp.tar.gz      # llama.cpp Docker 镜像
│   ├── litellm.tar.gz        # LiteLLM Docker 镜像
│   ├── docker-compose.yml    # 双模型配置
│   ├── litellm-config.yaml   # 当前使用的模型配置
│   ├── litellm-config-27b.yaml   # 27B 配置模板
│   ├── litellm-config-35b.yaml   # 35B-A3B 配置模板
│   ├── switch-model.sh       # 模型切换脚本
│   ├── start-services.sh     # 启动脚本
│   └── docker-setup/         # Docker 环境安装包
│       ├── DockerDesktopInstaller.exe
│       ├── wsl2-linux-kernel-x64.msi
│       ├── nvidia-container-toolkit.exe
│       └── DOCKER-INSTALL.md
│
├── workstation/              # 放到 Windows 工作站
│   ├── java/                 # Java 8 + Maven
│   │   ├── OpenJDK8U-*.zip
│   │   ├── apache-maven-*.zip
│   │   └── setup-java.bat
│   ├── dev-tools/            # Rust 交叉编译工具
│   │   ├── rustup-init.exe
│   │   ├── install-rust.bat
│   │   └── RUST-BUILD.md
│   ├── git/                  # Git 便携版
│   │   ├── PortableGit-*.exe
│   │   └── setup-git.bat
│   ├── vscode/               # VS Code + 插件
│   │   ├── VSCodeSetup-x64.exe
│   │   ├── extensions/       # .vsix 插件文件
│   │   └── VSCODE-SETUP.md
│   ├── claude-binary/        # Claude Code 二进制
│   │   ├── claude-windows-x64.zip
│   │   └── claude-windows-binary.bat
│   ├── skills-setup/         # Skills 安装脚本
│   └── INSTALL-ALL.bat       # 一键安装脚本
│
└── skills/                   # Claude Code Skills
    ├── anthropic-skills/
    ├── ecc-skills/
    └── code-review-skill/
\`\`\`

## 总大小估算

| 组件 | 大小 |
|-----|------|
| GGUF 模型 (27B) | ~16.7 GB |
| GGUF 模型 (35B-A3B) | ~22 GB |
| Docker 镜像 | ~1.2 GB |
| Docker Desktop 安装包 | ~600 MB |
| WSL2 + NVIDIA Toolkit | ~200 MB |
| Java (JDK + Maven) | ~200 MB |
| Rust 工具链 | ~500 MB |
| Git | ~50 MB |
| VS Code + 插件 | ~200 MB |
| Claude Code | ~50 MB |
| Skills | ~50 MB |
| **总计** | **~42 GB** |

## 部署步骤

### 1. 4090 服务器部署

#### 前提条件：安装 Docker 环境

如果 4090 服务器尚未安装 Docker，请先安装：

**步骤 1：安装 WSL2**
```powershell
# 以管理员身份运行 PowerShell
wsl --install
# 安装 WSL2 内核更新包
docker-setup\wsl2-linux-kernel-x64.msi
```

**步骤 2：安装 Docker Desktop**
```powershell
# 运行安装程序
docker-setup\DockerDesktopInstaller.exe
```

**步骤 3：安装 NVIDIA Container Toolkit**
```powershell
docker-setup\nvidia-container-toolkit.exe
```

**步骤 4：配置 NVIDIA 运行时**
打开 Docker Desktop -> Settings -> Docker Engine，添加：
```json
{
  "runtimes": {
    "nvidia": {
      "path": "nvidia-container-runtime",
      "runtimeArgs": []
    }
  }
}
```

详细说明请参考 `docker-setup/DOCKER-INSTALL.md`

#### 启动服务（默认使用 27B）

```bash
cd 4090-server
./start-services.sh
```

服务启动后：
- llama.cpp API: http://localhost:8080
- LiteLLM Proxy: http://0.0.0.0:4000

#### 模型切换

**切换到 35B-A3B：**
\`\`\`bash
./switch-model.sh 35b
docker-compose down && docker-compose up -d
\`\`\`

**切换回 27B：**
\`\`\`bash
./switch-model.sh 27b
docker-compose down && docker-compose up -d
\`\`\`

**手动切换（编辑 docker-compose.yml）：**
1. 注释掉当前启用的 llama-server 服务
2. 取消注释另一个 llama-server 服务
3. 修改 litellm 的 depends_on 指向启用的服务
4. 复制对应的 litellm-config-*.yaml 到 litellm-config.yaml
5. 重启：\`docker-compose down && docker-compose up -d\`

### 2. Windows 工作站部署

#### 方式一：一键安装（推荐）

1. 复制整个 workstation/ 目录到 Windows 机器
2. 运行 \`INSTALL-ALL.bat\`
3. 按提示完成 VS Code 安装
4. 编辑 \`claude-windows-binary.bat\`，将 \`<4090-IP>\` 替换为服务器 IP

#### 方式二：分步安装

**Java 环境：**
\`\`\`batch
cd workstation\java
# 解压 OpenJDK 和 Maven
# 运行 setup-java.bat 配置环境变量
\`\`\`

**Git：**
\`\`\`batch
cd workstation\git
PortableGit-2.43.0-64-bit.7z.exe -oPortableGit -y
# 运行 setup-git.bat
\`\`\`

**VS Code：**
\`\`\`batch
# 运行 VSCodeSetup-x64.exe 安装
# 运行 vscode\install-extensions.bat 安装插件
\`\`\`

**Claude Code：**
\`\`\`batch
# 解压 claude-windows-x64.zip 到 claude-binary/
# 编辑 claude-windows-binary.bat 配置服务器地址
\`\`\`

**Skills：**
\`\`\`batch
# 复制 skills 到用户目录
xcopy /E /I skills %USERPROFILE%\.claude\skills
\`\`\`

### 3. Rust 交叉编译配置

参考 \`workstation\dev-tools\RUST-BUILD.md\`：

1. 安装 Rust：\`dev-tools\install-rust.bat\`
2. 下载 musl 交叉编译工具链
3. 配置环境变量
4. 编译：
   \`\`\`batch
   cargo build --target aarch64-unknown-linux-musl --release
   \`\`\`

### 4. 启动 Claude Code

\`\`\`batch
claude-windows-binary.bat
\`\`\`

或使用 npm 方式（如已安装 Node）：
\`\`\`batch
claude-windows-npm.bat
\`\`\`

## 使用 Skills

在 Claude Code 中激活：
\`\`\`
/skill anthropic-skills/brainstorming
/skill ecc-skills/everything-claude-code:java-patterns
/skill ecc-skills/everything-claude-code:rust-patterns
/skill code-review-skill
\`\`\`

## 开发工作流程

1. **Java 项目重构**
   - 使用 VS Code 打开 Java 项目
   - 使用 Claude Code 辅助代码分析和重构建议
   - 运行 \`mvn clean compile\` 验证

2. **Rust 项目开发**
   - 创建新的 Rust 项目：\`cargo new my-project\`
   - 使用 VS Code + rust-analyzer 开发
   - 使用 Claude Code 辅助代码转换

3. **交叉编译部署**
   - 配置 musl 工具链
   - 编译：\`cargo build --target aarch64-unknown-linux-musl --release\`
   - 部署到麒麟 V10：\`scp target/.../my-app user@kylin:/usr/local/bin/\`

## 故障排除

### Java 问题
- 检查 JAVA_HOME 和 PATH 配置
- 运行 \`java -version\` 和 \`mvn -version\` 验证

### Rust 交叉编译问题
- 确认 musl 工具链已正确配置
- 检查 \`CARGO_TARGET_AARCH64_UNKNOWN_LINUX_MUSL_LINKER\` 环境变量
- 参考 RUST-BUILD.md 详细说明

### Claude Code 连接问题
- 确认 4090 服务器 IP 地址正确
- 检查防火墙 4000 端口是否开放
- 测试：\`curl http://<4090-ip>:4000/v1/models\`

### VS Code 插件问题
- 离线安装需使用 .vsix 文件
- 或通过 Extensions 视图点击 "..." -> "Install from VSIX"

## 参考链接

- [Qwen3.5-27B-GGUF](https://huggingface.co/unsloth/Qwen3.5-27B-GGUF)
- [llama.cpp](https://github.com/ggerganov/llama.cpp)
- [Rust 交叉编译](https://rust-lang.github.io/rustup/cross-compilation.html)
- [musl 交叉编译工具链](https://github.com/messense/AArch64-Musl-Toolchain)
EOF

echo -e "${GREEN}✓ 部署文档生成完成${NC}"
echo ""

# 13. 打包所有内容
echo -e "${YELLOW}[额外] 打包所有文件...${NC}"

cd "${DEPLOY_DIR}/.."
tar -czf "qwen-deploy-offline-complete.tar.gz" "$(basename ${DEPLOY_DIR})"

echo -e "${GREEN}========================================${NC}"
echo -e "${GREEN}  打包完成！${NC}"
echo -e "${GREEN}========================================${NC}"
echo ""
echo "部署包位置: ${DEPLOY_DIR}"
echo "总大小:"
du -sh "${DEPLOY_DIR}"
echo ""
echo "打包文件: ${DEPLOY_DIR}/../qwen-deploy-offline-complete.tar.gz"
du -sh "${DEPLOY_DIR}/../qwen-deploy-offline-complete.tar.gz" 2>/dev/null || echo "（打包可能还在进行中）"
echo ""
echo "传输文件到离线环境:"
echo "  4090-server/  -> 4090 GPU 服务器"
echo "  workstation/  -> Windows 工作站"
echo "  skills/       -> 工作站的 %USERPROFILE%\.claude\skills\"
echo ""
echo -e "${YELLOW}注意: 请编辑 claude-windows-binary.bat，将 <4090-IP> 替换为 4090 服务器 IP${NC}"
echo ""
echo "组件清单:"
echo "  ✓ Qwen 3.5-27B GGUF (Dense, 256K 上下文, Thinking)"
echo "  ✓ Qwen 3.5-35B-A3B GGUF (MoE, 256K 上下文, Thinking)"
echo "  ✓ 模型切换脚本 (switch-model.sh)"
echo "  ✓ llama.cpp + LiteLLM Docker 镜像"
echo "  ✓ Docker Desktop for Windows (安装包)"
echo "  ✓ WSL2 Linux 内核更新包"
echo "  ✓ NVIDIA Container Toolkit"
echo "  ✓ OpenJDK 8 + Maven"
echo "  ✓ Rust + aarch64-musl 交叉编译"
echo "  ✓ Git for Windows"
echo "  ✓ VS Code + 插件"
echo "  ✓ Claude Code (Windows/Linux/macOS)"
echo "  ✓ Skills (anthropic, ecc, code-review)"
echo ""
