#!/bin/bash
# Qwen 3.5 + Claude Code 离线部署打包脚本
# 在有网络的机器上运行，生成所有离线部署所需的文件

set -e

# 颜色输出
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m' # No Color

# 配置
DEPLOY_DIR="${HOME}/qwen-deploy-offline"
MODEL_NAME="Qwen/Qwen3.5-27B-AWQ"
NODE_VERSION="20.11.0"

echo -e "${GREEN}========================================${NC}"
echo -e "${GREEN}  Qwen 3.5 + Claude Code 离线部署打包工具${NC}"
echo -e "${GREEN}========================================${NC}"
echo ""

# 创建工作目录
echo -e "${YELLOW}[1/7] 创建工作目录...${NC}"
mkdir -p "${DEPLOY_DIR}"
cd "${DEPLOY_DIR}"
mkdir -p 4090-server workstation skills
echo -e "${GREEN}✓ 工作目录创建完成: ${DEPLOY_DIR}${NC}"
echo ""

# 1. 下载模型文件
echo -e "${YELLOW}[2/7] 下载 Qwen3.5-27B-AWQ 模型...${NC}"
echo "这将下载约 15GB 的模型文件，可能需要较长时间..."

if command -v huggingface-cli &> /dev/null; then
    huggingface-cli download "${MODEL_NAME}" \
        --local-dir "${DEPLOY_DIR}/4090-server/qwen3.5-27b-awq" \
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

echo "拉取 vLLM 镜像..."
docker pull vllm/vllm-openai:latest

echo "拉取 LiteLLM 镜像..."
docker pull ghcr.io/berriai/litellm:latest

echo "导出镜像（这会生成较大的文件，请耐心等待）..."
docker save vllm/vllm-openai:latest | gzip > "${DEPLOY_DIR}/4090-server/vllm.tar.gz"
docker save ghcr.io/berriai/litellm:latest | gzip > "${DEPLOY_DIR}/4090-server/litellm.tar.gz"

echo -e "${GREEN}✓ Docker 镜像导出完成${NC}"
echo ""

# 3. 生成 Docker Compose 配置
echo -e "${YELLOW}[4/7] 生成 Docker Compose 配置...${NC}"

cat > "${DEPLOY_DIR}/4090-server/docker-compose.yml" << 'EOF'
version: "3.8"

services:
  vllm:
    image: vllm/vllm-openai:latest
    container_name: qwen-vllm
    runtime: nvidia
    environment:
      - CUDA_VISIBLE_DEVICES=0
    volumes:
      - ./qwen3.5-27b-awq:/models:ro
    command: >
      --model /models
      --quantization awq
      --tensor-parallel-size 1
      --max-model-len 32768
      --gpu-memory-utilization 0.85
      --port 8000
    ports:
      - "127.0.0.1:8000:8000"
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
      - vllm
    restart: unless-stopped
EOF

cat > "${DEPLOY_DIR}/4090-server/litellm-config.yaml" << 'EOF'
model_list:
  - model_name: claude-3-sonnet-20240229
    litellm_params:
      model: openai/qwen
      api_base: http://vllm:8000/v1
      api_key: dummy

  - model_name: claude-3-5-sonnet-20240620
    litellm_params:
      model: openai/qwen
      api_base: http://vllm:8000/v1
      api_key: dummy

  - model_name: claude-3-opus-20240229
    litellm_params:
      model: openai/qwen
      api_base: http://vllm:8000/v1
      api_key: dummy

general_settings:
  master_key: sk-litellm-local
EOF

cat > "${DEPLOY_DIR}/4090-server/start-services.sh" << 'EOF'
#!/bin/bash
# 在 4090 服务器上运行此脚本启动服务

echo "加载 Docker 镜像..."
gunzip -c vllm.tar.gz | docker load
gunzip -c litellm.tar.gz | docker load

echo "启动服务..."
docker-compose up -d

echo "查看日志..."
docker-compose logs -f
EOF

chmod +x "${DEPLOY_DIR}/4090-server/start-services.sh"

echo -e "${GREEN}✓ Docker 配置生成完成${NC}"
echo ""

# 4. 下载 Node.js 便携版并安装 Claude Code
echo -e "${YELLOW}[5/7] 准备 Node.js 和 Claude Code...${NC}"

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

# 创建启动脚本
cat > "${DEPLOY_DIR}/workstation/claude-linux.sh" << EOF
#!/bin/bash
# Claude Code 启动脚本 (Linux)
# 使用前请修改 <4090-IP> 为你的 4090 服务器 IP

export PATH="\$(dirname \$0)/node-linux/bin:\$PATH"
export PATH="\$(dirname \$0)/node_modules/.bin:\$PATH"
export ANTHROPIC_API_KEY="sk-litellm-local"
export ANTHROPIC_API_BASE="http://<4090-IP>:4000"

claude
EOF

chmod +x "${DEPLOY_DIR}/workstation/claude-linux.sh"

# 创建 Windows 批处理脚本
cat > "${DEPLOY_DIR}/workstation/claude-windows.bat" << '@EOF'
@echo off
REM Claude Code 启动脚本 (Windows)
REM 使用前请修改 <4090-IP> 为你的 4090 服务器 IP

set "NODE_DIR=%~dp0node-win"
set "PATH=%NODE_DIR%;%PATH%"
set "ANTHROPIC_API_KEY=sk-litellm-local"
set "ANTHROPIC_API_BASE=http://<4090-IP>:4000"

claude.cmd
'@EOF

echo -e "${GREEN}✓ Node.js 和 Claude Code 准备完成${NC}"
echo ""

# 5. 下载所有 Skill
echo -e "${YELLOW}[6/7] 下载 Skills...${NC}"

cd "${DEPLOY_DIR}/skills"

echo "下载 Anthropic 官方 Skills..."
git clone --depth 1 https://github.com/anthropics/skills.git anthropic-skills || echo "警告: anthropic-skills 下载失败"

echo "下载 Everything Claude Code..."
git clone --depth 1 https://github.com/affaan-m/everything-claude-code.git ecc-skills || echo "警告: ecc-skills 下载失败"

echo "下载 Code Review Skill..."
git clone --depth 1 https://github.com/awesome-skills/code-review-skill.git code-review-skill || echo "警告: code-review-skill 下载失败"

echo -e "${GREEN}✓ Skills 下载完成${NC}"
echo ""

# 6. 生成部署说明文档
echo -e "${YELLOW}[7/7] 生成部署文档...${NC}"

cat > "${DEPLOY_DIR}/README.md" << 'EOF'
# Qwen 3.5 + Claude Code 离线部署包

## 目录结构

```
qwen-deploy-offline/
├── 4090-server/              # 放到 4090 GPU 服务器
│   ├── qwen3.5-27b-awq/      # 模型权重 (~15GB)
│   ├── vllm.tar.gz           # vLLM Docker 镜像
│   ├── litellm.tar.gz        # LiteLLM Docker 镜像
│   ├── docker-compose.yml    # Docker Compose 配置
│   ├── litellm-config.yaml   # LiteLLM 配置
│   └── start-services.sh     # 启动脚本
│
├── workstation/              # 放到工作站（运行 Claude Code）
│   ├── node-linux/           # Node.js (Linux)
│   ├── node-v20.11.0-win-x64.zip  # Node.js (Windows)
│   ├── node_modules/         # Claude Code 及依赖
│   ├── claude-linux.sh       # Linux 启动脚本
│   ├── claude-windows.bat    # Windows 启动脚本
│   └── package.json          # npm 配置
│
├── skills/                   # Claude Code Skills
│   ├── anthropic-skills/     # 官方 Skills
│   ├── ecc-skills/           # Everything Claude Code
│   └── code-review-skill/    # 代码审查 Skill
│
└── README.md                 # 本文件
```

## 部署步骤

### 1. 4090 服务器部署

```bash
cd 4090-server
./start-services.sh
```

服务启动后：
- vLLM API: http://localhost:8000
- LiteLLM Proxy: http://0.0.0.0:4000

### 2. 工作站部署

#### Linux:

1. 编辑 `claude-linux.sh`，将 `<4090-IP>` 替换为 4090 服务器的实际 IP
2. 复制 skills 到 Claude Code 目录：
   ```bash
   mkdir -p ~/.claude/skills
   cp -r skills/* ~/.claude/skills/
   ```
3. 运行 Claude Code：
   ```bash
   ./claude-linux.sh
   ```

#### Windows:

1. 解压 `node-v20.11.0-win-x64.zip` 到 `node-win` 文件夹
2. 编辑 `claude-windows.bat`，将 `<4090-IP>` 替换为 4090 服务器的实际 IP
3. 复制 skills 到 Claude Code 目录：
   ```
   %USERPROFILE%\.claude\skills\
   ```
4. 运行 Claude Code：
   ```
   claude-windows.bat
   ```

## 验证

在 4090 服务器测试 API：
```bash
curl http://localhost:4000/v1/models
curl http://localhost:4000/v1/chat/completions \
  -H "Authorization: Bearer sk-litellm-local" \
  -H "Content-Type: application/json" \
  -d '{
    "model": "claude-3-sonnet-20240229",
    "messages": [{"role": "user", "content": "Hello"}]
  }'
```

在工作站运行：
```bash
claude
# 应该能正常启动并连接到本地 Qwen 服务
```

## 使用 Skills

在 Claude Code 中激活 skill：
```
/skill anthropic-skills/brainstorming
/skill ecc-skills/everything-claude-code:cpp-testing
/skill code-review-skill
```

## 故障排除

### 4090 服务器

1. 检查 Docker 和 nvidia-docker 是否安装
2. 检查模型文件是否完整
3. 查看日志：`docker-compose logs -f`

### 工作站

1. 确认能 ping 通 4090 服务器的 4000 端口
2. 检查环境变量是否正确设置
3. 检查 skills 是否正确复制到 `~/.claude/skills/`

## 模型信息

- **模型**: Qwen/Qwen3.5-27B-AWQ
- **量化**: 4-bit AWQ
- **显存需求**: 约 18-20GB (适合 RTX 4090 24GB)
- **最大上下文**: 32768 tokens
EOF

echo -e "${GREEN}✓ 部署文档生成完成${NC}"
echo ""

# 7. 打包所有内容
echo -e "${YELLOW}[额外] 打包所有文件...${NC}"

cd "${DEPLOY_DIR}/.."
tar -czf "qwen-deploy-offline.tar.gz" "$(basename ${DEPLOY_DIR})"

echo -e "${GREEN}========================================${NC}"
echo -e "${GREEN}  打包完成！${NC}"
echo -e "${GREEN}========================================${NC}"
echo ""
echo "部署包位置: ${DEPLOY_DIR}"
echo "总大小:"
du -sh "${DEPLOY_DIR}"
echo ""
echo "打包文件: ${DEPLOY_DIR}/../qwen-deploy-offline.tar.gz"
du -sh "${DEPLOY_DIR}/../qwen-deploy-offline.tar.gz" 2>/dev/null || echo "（打包可能还在进行中）"
echo ""
echo "传输文件到离线环境:"
echo "  4090-server/  -> 4090 GPU 服务器"
echo "  workstation/  -> 工作站（运行 Claude Code）"
echo "  skills/       -> 工作站的 ~/.claude/skills/"
echo ""
echo -e "${YELLOW}注意: 请编辑 claude-linux.sh 和 claude-windows.bat${NC}"
echo -e "${YELLOW}      将 <4090-IP> 替换为 4090 服务器的实际 IP 地址${NC}"
