#!/bin/bash
# Qwen 3.5 + Claude Code 离线部署打包脚本 (GGUF 版本)
# 使用 llama.cpp 替代 vLLM，体积更小，部署更简单
# 支持 256K 上下文和 thinking 模式

set -e

# 颜色输出
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m' # No Color

# 配置
DEPLOY_DIR="${HOME}/qwen-deploy-offline"
MODEL_REPO="unsloth/Qwen3.5-27B-GGUF"
QUANT="Q4_K_M"
NODE_VERSION="20.11.0"
CONTEXT_SIZE="262144"  # 256K 上下文

echo -e "${GREEN}========================================${NC}"
echo -e "${GREEN}  Qwen 3.5 + Claude Code 离线部署打包工具${NC}"
echo -e "${GREEN}  (GGUF + llama.cpp + 256K 上下文)${NC}"
echo -e "${GREEN}========================================${NC}"
echo ""

# 创建工作目录
echo -e "${YELLOW}[1/7] 创建工作目录...${NC}"
mkdir -p "${DEPLOY_DIR}"
cd "${DEPLOY_DIR}"
mkdir -p 4090-server/models workstation/claude-binary skills
echo -e "${GREEN}✓ 工作目录创建完成: ${DEPLOY_DIR}${NC}"
echo ""

# 1. 下载模型文件
echo -e "${YELLOW}[2/7] 下载 Qwen3.5-27B-GGUF 模型...${NC}"
echo "模型: ${MODEL_REPO}"
echo "量化: ${QUANT}"
echo "上下文: 256K tokens"
echo "这将下载约 16-17GB 的模型文件..."
echo ""

if command -v huggingface-cli &> /dev/null; then
    huggingface-cli download "${MODEL_REPO}" \
        --include "*${QUANT}.gguf" \
        --local-dir "${DEPLOY_DIR}/4090-server/models/qwen3.5-27b-gguf" \
        --local-dir-use-symlinks False
    echo -e "${GREEN}✓ 模型下载完成${NC}"
else
    echo -e "${RED}✗ huggingface-cli 未安装${NC}"
    echo "请先安装: pip install huggingface-hub"
    exit 1
fi
echo ""

# 2. 拉取并导出 Docker 镜像
echo -e "${YELLOW}[3/7] 拉取并导出 Docker 镜像...${NC}"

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

# 3. 生成 Docker Compose 配置
echo -e "${YELLOW}[4/7] 生成 Docker Compose 配置...${NC}"

cat > "${DEPLOY_DIR}/4090-server/docker-compose.yml" << EOF
version: "3.8"

services:
  llama-server:
    image: ghcr.io/ggerganov/llama.cpp:server-cuda
    container_name: qwen-llama-server
    runtime: nvidia
    environment:
      - CUDA_VISIBLE_DEVICES=0
      - GGML_CUDA_NO_PINNED=1
    volumes:
      - ./models/qwen3.5-27b-gguf:/models:ro
    command: >
      -m /models/Qwen3.5-27B-${QUANT}.gguf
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
      - llama-server
    restart: unless-stopped
EOF

cat > "${DEPLOY_DIR}/4090-server/litellm-config.yaml" << 'EOF'
model_list:
  - model_name: claude-opus-4-6
    litellm_params:
      model: openai/qwen
      api_base: http://llama-server:8080/v1
      api_key: dummy
      # 启用 thinking 模式 (可选)
      extra_body:
        chat_template_kwargs:
          enable_thinking: true

general_settings:
  master_key: sk-litellm-local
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
echo "查看日志 (按 Ctrl+C 退出):"
docker-compose logs -f
EOF

chmod +x "${DEPLOY_DIR}/4090-server/start-services.sh"

echo -e "${GREEN}✓ Docker 配置生成完成${NC}"
echo "  上下文长度: ${CONTEXT_SIZE} tokens (256K)"
echo "  模型名称: claude-opus-4-6"
echo "  Thinking 模式: 已启用"
echo ""

# 4. 下载 Claude Code 独立二进制（推荐方式）
echo -e "${YELLOW}[5/7] 下载 Claude Code 独立二进制...${NC}"

cd "${DEPLOY_DIR}/workstation/claude-binary"

# 下载各平台二进制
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

# 5. 下载 Node.js 便携版并安装 Claude Code（备用方式）
echo -e "${YELLOW}[6/7] 准备 Node.js 和 Claude Code (npm 方式，备用)...${NC}"

cd "${DEPLOY_DIR}/workstation"

# 下载 Node.js（同时准备 Linux 和 Windows 版本）
echo "下载 Node.js for Linux..."
curl -L -o "node-v${NODE_VERSION}-linux-x64.tar.xz" \
    "https://nodejs.org/dist/v${NODE_VERSION}/node-v${NODE_VERSION}-linux-x64.tar.xz"

echo "下载 Node.js for Windows..."
curl -L -o "node-v${NODE_VERSION}-win-x64.zip" \
    "https://nodejs.org/dist/v${NODE_VERSION}/node-v${NODE_VERSION}-win-x64.zip"

# 解压 Linux 版本并安装 Claude Code
echo "解压 Node.js (Linux)..."
tar -xf "node-v${NODE_VERSION}-linux-x64.tar.xz"
mv "node-v${NODE_VERSION}-linux-x64" node-linux

# 使用刚下载的 Node.js 安装 Claude Code
echo "安装 Claude Code..."
export PATH="${DEPLOY_DIR}/workstation/node-linux/bin:$PATH"
"${DEPLOY_DIR}/workstation/node-linux/bin/npm" install @anthropic-ai/claude-code

# 创建 npm 方式启动脚本
cat > "${DEPLOY_DIR}/workstation/claude-linux-npm.sh" << 'EOF'
#!/bin/bash
# Claude Code 启动脚本 (Linux, npm 方式)
# 使用前请修改 <4090-IP> 为你的 4090 服务器 IP

export PATH="$(dirname "$0")/node-linux/bin:$PATH"
export PATH="$(dirname "$0")/node_modules/.bin:$PATH"
export ANTHROPIC_API_KEY="sk-litellm-local"
export ANTHROPIC_API_BASE="http://<4090-IP>:4000"

claude "$@"
EOF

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

chmod +x "${DEPLOY_DIR}/workstation/claude-linux-npm.sh"

echo -e "${GREEN}✓ Node.js 和 Claude Code (npm 方式) 准备完成${NC}"
echo ""

# 6. 下载所有 Skill
echo -e "${YELLOW}[7/7] 下载 Skills...${NC}"

cd "${DEPLOY_DIR}/skills"

echo "下载 Anthropic 官方 Skills..."
git clone --depth 1 https://github.com/anthropics/skills.git anthropic-skills || echo "警告: anthropic-skills 下载失败"

echo "下载 Everything Claude Code..."
git clone --depth 1 https://github.com/affaan-m/everything-claude-code.git ecc-skills || echo "警告: ecc-skills 下载失败"

echo "下载 Code Review Skill..."
git clone --depth 1 https://github.com/awesome-skills/code-review-skill.git code-review-skill || echo "警告: code-review-skill 下载失败"

echo -e "${GREEN}✓ Skills 下载完成${NC}"
echo ""

# 7. 生成部署说明文档
echo -e "${YELLOW}[额外] 生成部署文档...${NC}"

cat > "${DEPLOY_DIR}/README.md" << EOF
# Qwen 3.5 + Claude Code 离线部署包 (GGUF 版本)

使用 llama.cpp + GGUF 格式，支持 256K 上下文和 thinking 模式。

## 特性

- ✅ 256K 上下文长度
- ✅ Thinking/Non-thinking 双模式
- ✅ Claude API 兼容 (claude-opus-4-6)
- ✅ 轻量级部署 (~18.5GB 总大小)

## 目录结构

\`\`\`
qwen-deploy-offline/
├── 4090-server/              # 放到 4090 GPU 服务器
│   ├── models/
│   │   └── qwen3.5-27b-gguf/ # GGUF 模型文件 (~16.7GB)
│   │       └── Qwen3.5-27B-Q4_K_M.gguf
│   ├── llama-cpp.tar.gz      # llama.cpp Docker 镜像
│   ├── litellm.tar.gz        # LiteLLM Docker 镜像
│   ├── docker-compose.yml    # Docker Compose 配置
│   ├── litellm-config.yaml   # LiteLLM 配置
│   └── start-services.sh     # 启动脚本
│
├── workstation/              # 放到工作站（运行 Claude Code）
│   ├── claude-binary/        # Claude Code 独立二进制 (推荐)
│   │   ├── claude            # Linux 可执行文件
│   │   ├── claude-macos-*.tar.gz  # macOS 版本
│   │   └── claude-windows-x64.zip # Windows 版本
│   ├── node-linux/           # Node.js (Linux) - 备用
│   ├── node-win.zip          # Node.js (Windows) - 备用
│   ├── node_modules/         # Claude Code npm 依赖 - 备用
│   ├── claude-linux-binary.sh   # Linux 启动脚本 (二进制)
│   ├── claude-macos-binary.sh   # macOS 启动脚本 (二进制)
│   ├── claude-windows-binary.bat # Windows 启动脚本 (二进制)
│   ├── claude-linux-npm.sh      # Linux 启动脚本 (npm)
│   └── claude-windows-npm.bat   # Windows 启动脚本 (npm)
│
├── skills/                   # Claude Code Skills
│   ├── anthropic-skills/     # 官方 Skills
│   ├── ecc-skills/           # Everything Claude Code
│   └── code-review-skill/    # 代码审查 Skill
│
└── README.md                 # 本文件
\`\`\`

## 总大小

| 组件 | 大小 |
|-----|------|
| GGUF 模型 (Q4_K_M) | ~16.7 GB |
| llama.cpp Docker | ~0.2 GB |
| LiteLLM Docker | ~1 GB |
| Claude Code 二进制 | ~50-100 MB |
| Node.js (备用) | ~100 MB |
| Skills | ~0.05 GB |
| **总计** | **~18.5 GB** |

## 部署步骤

### 1. 4090 服务器部署

\`\`\`bash
cd 4090-server
./start-services.sh
\`\`\`

服务启动后：
- llama.cpp API: http://localhost:8080
- LiteLLM Proxy: http://0.0.0.0:4000

### 2. 工作站部署

#### 方式一：独立二进制（推荐，无需 Node.js）

**Linux:**

1. 解压二进制（如果还没解压）:
   \`\`\`bash
   cd workstation/claude-binary
   tar -xzf claude-linux-x64.tar.gz
   \`\`\`
2. 编辑 \`../claude-linux-binary.sh\`，将 \`<4090-IP>\` 替换为 4090 服务器的实际 IP
3. 复制 skills:
   \`\`\`bash
   mkdir -p ~/.claude/skills
   cp -r skills/* ~/.claude/skills/
   \`\`\`
4. 运行:
   \`\`\`bash
   ./claude-linux-binary.sh
   \`\`\`

**macOS:**

1. 解压对应版本（ARM64 或 x64）
2. 编辑 \`claude-macos-binary.sh\`，替换 IP
3. 复制 skills
4. 运行脚本

**Windows:**

1. 解压 \`claude-windows-x64.zip\`
2. 编辑 \`claude-windows-binary.bat\`，替换 IP
3. 复制 skills
4. 运行批处理文件

#### 方式二：npm 方式（备用）

如果需要使用 npm 方式，参考 \`claude-*-npm.sh/bat\` 脚本。

## 验证

在 4090 服务器测试 API：

\`\`\`bash
# 测试模型列表
curl http://localhost:4000/v1/models

# 测试普通模式
curl http://localhost:4000/v1/chat/completions \\
  -H "Authorization: Bearer sk-litellm-local" \\
  -H "Content-Type: application/json" \\
  -d '{
    "model": "claude-opus-4-6",
    "messages": [{"role": "user", "content": "Hello"}]
  }'

# 测试 thinking 模式
curl http://localhost:4000/v1/chat/completions \\
  -H "Authorization: Bearer sk-litellm-local" \\
  -H "Content-Type: application/json" \\
  -d '{
    "model": "claude-opus-4-6",
    "messages": [{"role": "user", "content": "Solve step by step: 15 * 24 = ?"}],
    "extra_body": {
      "chat_template_kwargs": {"enable_thinking": true}
    }
  }'
\`\`\`

在工作站运行：

\`\`\`bash
claude
# 应该能正常启动并连接到本地 Qwen 服务
\`\`\`

## Thinking 模式

Qwen3.5-27B 原生支持 thinking 模式：

- **启用**: 在请求中添加 \`enable_thinking: true\`
- **效果**: 模型会先进行推理思考，再给出答案
- **适用场景**: 复杂问题、编程、数学推理

当前配置已默认启用 thinking 模式。

## 使用 Skills

在 Claude Code 中激活：
\`\`\`
/skill anthropic-skills/brainstorming
/skill ecc-skills/everything-claude-code:cpp-testing
/skill code-review-skill
\`\`\`

## 模型信息

- **模型**: unsloth/Qwen3.5-27B-GGUF
- **量化**: Q4_K_M
- **大小**: ~16.7GB
- **上下文**: 256K tokens (262144)
- **Thinking**: 支持
- **推理后端**: llama.cpp (CUDA)

## 故障排除

### 4090 服务器

1. 检查 Docker 和 nvidia-docker 是否安装
2. 检查模型文件是否完整
3. 查看日志：\`docker-compose logs -f\`
4. 检查 GPU 是否可用：\`nvidia-smi\`
5. **256K 上下文 OOM**: 如果遇到显存不足，编辑 docker-compose.yml 将 \`-c 262144\` 改为 \`-c 131072\` (128K)

### 工作站

1. 确认能 ping 通 4090 服务器的 4000 端口
2. 检查环境变量是否正确设置
3. 检查 skills 是否正确复制到 \`~/.claude/skills/\`
4. **二进制权限问题**: Linux/macOS 需要执行权限 \`chmod +x claude\`

## 参考链接

- [Qwen3.5-27B-GGUF](https://huggingface.co/unsloth/Qwen3.5-27B-GGUF)
- [llama.cpp](https://github.com/ggerganov/llama.cpp)
- [LiteLLM](https://github.com/BerriAI/litellm)
- [Claude Code](https://github.com/anthropics/claude-code)
- [Claude Code Releases](https://github.com/anthropics/claude-code/releases)
EOF

# 8. 创建传输清单
cat > "${DEPLOY_DIR}/TRANSFER.md" << 'EOF'
# 传输清单

## 4090 服务器需要以下文件：

```
4090-server/
├── models/qwen3.5-27b-gguf/Qwen3.5-27B-Q4_K_M.gguf  (16.7 GB)
├── llama-cpp.tar.gz                                 (~200 MB)
├── litellm.tar.gz                                   (~1 GB)
├── docker-compose.yml                               (1 KB)
├── litellm-config.yaml                              (1 KB)
└── start-services.sh                                (1 KB)
```

## 工作站需要以下文件：

### 推荐方式（独立二进制）：
```
workstation/
├── claude-binary/
│   ├── claude-linux-x64.tar.gz    # 选择对应平台
│   ├── claude-macos-arm64.tar.gz
│   ├── claude-macos-x64.tar.gz
│   └── claude-windows-x64.zip
├── claude-linux-binary.sh          # 启动脚本
├── claude-macos-binary.sh
└── claude-windows-binary.bat
```

### 备用方式（npm）：
```
workstation/
├── node-linux/                     (~100 MB)
├── node-win.zip                    (~30 MB)
├── node_modules/                   (~300 MB)
├── claude-linux-npm.sh
└── claude-windows-npm.bat
```

## Skills 需要复制到工作站：

```
skills/
├── anthropic-skills/
├── ecc-skills/
└── code-review-skill/
```

复制到：
- Linux/macOS: `~/.claude/skills/`
- Windows: `%USERPROFILE%\.claude\skills\`

## 传输方式建议：

1. **移动硬盘/SSD** - 最快最稳定
2. **局域网 rsync/scp** - 如果两台机器可以临时连接
3. **分卷压缩** - 如果需要用 U 盘传输

## 分卷压缩命令（可选）：

```bash
# 在有网机器分卷
cd ~/qwen-deploy-offline
tar -czf - 4090-server/models | split -b 4G - 4090-models-part-
tar -czf - 4090-server/*.tar.gz workstation/claude-binary/*.tar.gz workstation/claude-binary/*.zip | split -b 2G - binaries-part-

# 在离线机器合并
cat 4090-models-part-* | tar -xzf -
cat binaries-part-* | tar -xzf -
```
EOF

echo -e "${GREEN}✓ 部署文档生成完成${NC}"
echo ""

# 9. 打包所有内容
echo -e "${YELLOW}[额外] 打包所有文件...${NC}"

cd "${DEPLOY_DIR}/.."
tar -czf "qwen-deploy-offline-gguf.tar.gz" "$(basename ${DEPLOY_DIR})"

echo -e "${GREEN}========================================${NC}"
echo -e "${GREEN}  打包完成！${NC}"
echo -e "${GREEN}========================================${NC}"
echo ""
echo "部署包位置: ${DEPLOY_DIR}"
echo "总大小:"
du -sh "${DEPLOY_DIR}"
echo ""
echo "打包文件: ${DEPLOY_DIR}/../qwen-deploy-offline-gguf.tar.gz"
du -sh "${DEPLOY_DIR}/../qwen-deploy-offline-gguf.tar.gz" 2>/dev/null || echo "（打包可能还在进行中）"
echo ""
echo "传输文件到离线环境:"
echo "  4090-server/  -> 4090 GPU 服务器"
echo "  workstation/  -> 工作站（运行 Claude Code）"
echo "  skills/       -> 工作站的 ~/.claude/skills/"
echo ""
echo -e "${YELLOW}注意: 请编辑启动脚本，将 <4090-IP> 替换为 4090 服务器的实际 IP 地址${NC}"
echo ""
echo "模型信息:"
echo "  模型: unsloth/Qwen3.5-27B-GGUF"
echo "  量化: Q4_K_M"
echo "  大小: ~16.7GB"
echo "  上下文: ${CONTEXT_SIZE} tokens (256K)"
echo "  Thinking: 支持"
echo "  Claude API: claude-opus-4-6"
echo ""
