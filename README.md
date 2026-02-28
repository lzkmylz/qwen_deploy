# Qwen 3.5 + Claude Code 离线部署方案

## 概述

基于 Docker 在一台不联网的 RTX 4090 显卡电脑上部署 Qwen 3.5 大模型，为局域网办公环境提供服务，支持在局域网环境使用 Claude Code。

**支持双模型切换:**
- **Qwen3.5-27B** (Dense) - 默认，速度更快
- **Qwen3.5-35B-A3B** (MoE) - 总参数更大

## 方案选型

### 为什么选择 GGUF + llama.cpp？

| 对比项 | llama.cpp + GGUF | vLLM + AWQ |
|-------|------------------|-----------|
| 模型大小 | ~16.7 GB (Q4_K_M) | ~15 GB |
| Docker 镜像 | ~200 MB | ~13 GB |
| 总传输大小 | **~18.5 GB** | ~30 GB |
| 部署复杂度 | **简单** | 复杂 |
| 4090 性能 | 良好 | 优秀 |
| 离线依赖 | 少 | 多 |

考虑到离线部署的便利性和传输体积，选择 **GGUF + llama.cpp** 方案。

## 架构设计

```
┌─────────────────┐     ┌─────────────────┐     ┌─────────────────┐
│  Claude Code    │────▶│   LiteLLM Proxy │────▶│  llama.cpp      │
│  (Windows工作站) │     │  (Docker容器)    │     │  (Docker容器)   │
│                 │     │                 │     │  Qwen3.5        │
└─────────────────┘     └─────────────────┘     │  27B / 35B-A3B  │
       │                                        │  Thinking 模式   │
       │              局域网                           │
       └───────────────────────────────────────────────┘
                      (Windows 4090 服务器)
                              + Docker Desktop
                              + NVIDIA Container Toolkit
```

## 支持的模型

| 模型 | 总参数量 | 激活参数量 | Q4 大小 | 4090 性能 | 架构 |
|-----|---------|-----------|---------|----------|------|
| **Qwen3.5-27B** (默认) | 27B | 27B (Dense) | ~16.7GB | ⭐⭐⭐⭐⭐ | Dense |
| **Qwen3.5-35B-A3B** | 35B | 3B (MoE) | ~22GB | ⭐⭐⭐ | MoE |

**选择建议：**
- **27B**: 速度更快，显存占用低，推荐日常使用
- **35B-A3B**: MoE架构，总参数更大，适合需要更大模型能力的场景

**注意：** 两个模型无法同时加载（4090 24GB 显存限制），需手动切换。

## 模型切换

### 使用切换脚本

```bash
cd 4090-server

# 切换到 35B-A3B
./switch-model.sh 35b
docker-compose down && docker-compose up -d

# 切换回 27B
./switch-model.sh 27b
docker-compose down && docker-compose up -d
```

### 手动切换

1. 编辑 `docker-compose.yml`：
   - 注释当前启用的 `llama-server-27b` 或 `llama-server-35b`
   - 取消注释另一个服务
   - 修改 `litellm` 的 `depends_on` 指向启用的服务

2. 复制对应的 LiteLLM 配置：
   ```bash
   cp litellm-config-27b.yaml litellm-config.yaml  # 或 litellm-config-35b.yaml
   ```

3. 重启服务：
   ```bash
   docker-compose down && docker-compose up -d
   ```

## 组件说明

### 1. 模型: Qwen3.5-27B-GGUF / Qwen3.5-35B-A3B-GGUF

- **来源**: `unsloth/Qwen3.5-27B-GGUF` / `unsloth/Qwen3.5-35B-A3B-GGUF` (HuggingFace)
- **量化级别**: Q4_K_M
- **文件大小**:
  - 27B: ~16.7 GB
  - 35B-A3B: ~22 GB
- **上下文长度**: 256K tokens (262144)
- **显存需求**:
  - 27B: ~18-20GB
  - 35B-A3B: ~22-24GB
- **Thinking 能力**: ✅ **支持**，可通过参数启用/禁用思考模式

### Thinking 模式说明

Qwen3.5-27B 原生支持 **thinking/non-thinking** 双模式：

- **Thinking 模式**: 模型会在回复前进行推理思考，适合复杂任务、编程、数学推理
- **Non-thinking 模式**: 直接回复，响应更快，适合简单对话

通过 LiteLLM 配置可以控制此行为。

### 2. 推理后端: llama.cpp (CUDA)

- **镜像**: `ghcr.io/ggerganov/llama.cpp:server-cuda`
- **大小**: ~200 MB
- **特点**: 轻量级，支持 OpenAI-compatible API，支持 256K 上下文

### 3. API 代理: LiteLLM

- **镜像**: `ghcr.io/berriai/litellm:latest`
- **大小**: ~1 GB
- **作用**: 将 Claude API 格式映射到 llama.cpp 的 OpenAI 格式
- **模型映射**: `claude-opus-4-6` → Qwen3.5-27B

### 4. 客户端: Claude Code

- **安装方式**:
  - 方式一：便携版 Node.js + npm 安装
  - 方式二：独立二进制可执行文件
- **配置**: 通过环境变量指向本地 LiteLLM 服务

## Claude Code 安装包准备

### 方式一：Node.js + npm（跨平台）

```bash
# 下载 Node.js 便携版
# Linux:
curl -L -o node-v20.11.0-linux-x64.tar.xz \
    https://nodejs.org/dist/v20.11.0/node-v20.11.0-linux-x64.tar.xz

# Windows:
curl -L -o node-v20.11.0-win-x64.zip \
    https://nodejs.org/dist/v20.11.0/node-v20.11.0-win-x64.zip

# 安装 Claude Code
./node/bin/npm install @anthropic-ai/claude-code
```

### 方式二：独立二进制（推荐，无需 Node.js）

从 GitHub Releases 下载 Claude Code 独立二进制文件：

```bash
# macOS (ARM64 - Apple Silicon)
curl -L -o claude-macos-arm64.tar.gz \
    https://github.com/anthropics/claude-code/releases/latest/download/claude-macos-arm64.tar.gz

# macOS (x64 - Intel)
curl -L -o claude-macos-x64.tar.gz \
    https://github.com/anthropics/claude-code/releases/latest/download/claude-macos-x64.tar.gz

# Linux (x64)
curl -L -o claude-linux-x64.tar.gz \
    https://github.com/anthropics/claude-code/releases/latest/download/claude-linux-x64.tar.gz

# Windows (x64)
curl -L -o claude-windows-x64.zip \
    https://github.com/anthropics/claude-code/releases/latest/download/claude-windows-x64.zip
```

解压后直接使用，无需 Node.js 环境。

## 目录结构

```
qwen-deploy-offline/
├── 4090-server/              # 放到 Windows 4090 GPU 服务器
│   ├── models/
│   │   ├── qwen3.5-27b-gguf/    # Qwen3.5-27B GGUF (~16.7GB)
│   │   └── qwen3.5-35b-a3b-gguf/ # Qwen3.5-35B-A3B GGUF (~22GB)
│   ├── llama-cpp.tar.gz      # llama.cpp Docker 镜像
│   ├── litellm.tar.gz        # LiteLLM Docker 镜像
│   ├── docker-compose.yml    # Docker Compose 配置（双模型）
│   ├── litellm-config.yaml   # 当前使用的模型配置
│   ├── litellm-config-27b.yaml  # 27B 配置模板
│   ├── litellm-config-35b.yaml  # 35B-A3B 配置模板
│   ├── switch-model.sh       # 模型切换脚本
│   ├── start-services.sh     # 启动脚本
│   └── docker-setup/         # Docker 环境安装包
│       ├── DockerDesktopInstaller.exe
│       ├── wsl2-linux-kernel-x64.msi
│       └── DOCKER-INSTALL.md
│
├── workstation/              # 放到 Windows 工作站
│   ├── claude-binary/        # Claude Code 独立二进制
│   │   ├── claude.exe        # Windows 可执行文件
│   │   └── claude-windows-binary.bat
│   ├── java/                 # Java 8 + Maven
│   ├── dev-tools/            # Rust 交叉编译
│   ├── git/                  # Git 便携版
│   ├── vscode/               # VS Code + 插件
│   └── INSTALL-ALL.bat       # 一键安装脚本
│
├── skills/                   # Claude Code Skills
│   ├── anthropic-skills/
│   ├── ecc-skills/
│   └── code-review-skill/
│
└── README.md                 # 本文件
```

## Docker Compose 配置 (4090服务器)

```yaml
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
      -m /models/Qwen3.5-27B-Q4_K_M.gguf
      --host 0.0.0.0
      --port 8080
      -c 262144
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
```

## LiteLLM 配置

```yaml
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
```

## 工作站启动脚本

### 二进制方式（推荐）

**Linux/macOS (`claude-linux-binary.sh`):**
```bash
#!/bin/bash
export ANTHROPIC_API_KEY="sk-litellm-local"
export ANTHROPIC_API_BASE="http://<4090-IP>:4000"

$(dirname $0)/claude-binary/claude "$@"
```

**Windows (`claude-windows-binary.bat`):**
```batch
@echo off
set "ANTHROPIC_API_KEY=sk-litellm-local"
set "ANTHROPIC_API_BASE=http://<4090-IP>:4000"

%~dp0claude-binary\claude.exe %*
```

### npm 方式（备用）

**Linux (`claude-linux.sh`):**
```bash
#!/bin/bash
export PATH="$(dirname $0)/node-linux/bin:$PATH"
export PATH="$(dirname $0)/node_modules/.bin:$PATH"
export ANTHROPIC_API_KEY="sk-litellm-local"
export ANTHROPIC_API_BASE="http://<4090-IP>:4000"

claude "$@"
```

## 打包脚本

使用 `prepare-offline-deployment-gguf.sh` 脚本在有网络的机器上一键打包所有依赖。

### 脚本功能

1. 下载 Qwen3.5-27B-GGUF 模型 (Q4_K_M)
2. 拉取并导出 Docker 镜像
3. 生成 Docker Compose 配置 (256K 上下文)
4. 准备 Claude Code 安装包
   - Node.js 便携版 + npm 安装 (备用)
   - 独立二进制可执行文件 (推荐)
5. 下载所有 Skills
6. 生成部署文档

### 使用方法

```bash
chmod +x prepare-offline-deployment-gguf.sh
./prepare-offline-deployment-gguf.sh
```

## 部署步骤

### 1. 4090 服务器部署

```bash
cd 4090-server
./start-services.sh
```

服务启动后：
- llama.cpp API: http://localhost:8080
- LiteLLM Proxy: http://0.0.0.0:4000

### 2. 工作站部署

#### 方式一：独立二进制（推荐）

1. 解压 `claude-binary/` 到合适位置
2. 编辑启动脚本，将 `<4090-IP>` 替换为 4090 服务器的实际 IP
3. 复制 skills：
   ```bash
   mkdir -p ~/.claude/skills
   cp -r skills/* ~/.claude/skills/
   ```
4. 运行：
   ```bash
   ./claude-linux-binary.sh
   ```

#### 方式二：npm 方式（备用）

1. 解压 Node.js 并安装依赖（见前文）
2. 编辑启动脚本，替换 IP 地址
3. 复制 skills
4. 运行对应脚本

## 验证

在 4090 服务器测试 API：

```bash
curl http://localhost:4000/v1/models

# 测试普通模式
curl http://localhost:4000/v1/chat/completions \
  -H "Authorization: Bearer sk-litellm-local" \
  -H "Content-Type: application/json" \
  -d '{
    "model": "claude-opus-4-6",
    "messages": [{"role": "user", "content": "Hello"}]
  }'

# 测试 thinking 模式
curl http://localhost:4000/v1/chat/completions \
  -H "Authorization: Bearer sk-litellm-local" \
  -H "Content-Type: application/json" \
  -d '{
    "model": "claude-opus-4-6",
    "messages": [{"role": "user", "content": "Solve this step by step: 15 * 24 = ?"}],
    "extra_body": {
      "chat_template_kwargs": {"enable_thinking": true}
    }
  }'
```

在工作站运行：

```bash
claude
# 应该能正常启动并连接到本地 Qwen 服务
```

## Skills 列表

| Skill | 来源 | 用途 |
|-------|------|------|
| anthropic-skills | 官方 | 头脑风暴、图表生成等 |
| ecc-skills | 社区 | Everything Claude Code，含编程语言支持 |
| code-review-skill | 社区 | 代码审查最佳实践 |

### 使用方法

在 Claude Code 中激活：
```
/skill anthropic-skills/brainstorming
/skill ecc-skills/everything-claude-code:cpp-testing
/skill code-review-skill
```

## 传输建议

### 总大小

| 组件 | 大小 |
|-----|------|
| GGUF 模型 (Q4_K_M) | ~16.7 GB |
| llama.cpp Docker | ~0.2 GB |
| LiteLLM Docker | ~1 GB |
| Claude Code 二进制 | ~50-100 MB |
| Node.js (备用) | ~100 MB |
| Skills | ~0.05 GB |
| **总计** | **~18.5 GB** |

### 传输方式

1. **移动硬盘/SSD** - 最快最稳定
2. **局域网 rsync/scp** - 如果两台机器可以临时连接
3. **分卷压缩** - 如果需要用 U 盘传输

### 分卷压缩命令

```bash
# 在有网机器分卷
cd ~/qwen-deploy-offline
tar -czf - 4090-server/models | split -b 4G - 4090-models-part-
tar -czf - 4090-server/*.tar.gz | split -b 2G - 4090-images-part-

# 在离线机器合并
cat 4090-models-part-* | tar -xzf -
cat 4090-images-part-* | tar -xzf -
```

## 故障排除

### 4090 服务器

1. 检查 Docker 和 nvidia-docker 是否安装
2. 检查模型文件是否完整
3. 查看日志：`docker-compose logs -f`
4. 检查 GPU 是否可用：`nvidia-smi`
5. **256K 上下文问题**: 如果遇到 OOM，尝试减小 `-c` 参数到 131072 (128K)

### 工作站

1. 确认能 ping 通 4090 服务器的 4000 端口
2. 检查环境变量是否正确设置
3. 检查 skills 是否正确复制到 `~/.claude/skills/`
4. **二进制权限问题**: Linux/macOS 需要执行权限 `chmod +x claude`

## 参考链接

- [Qwen3.5-27B-GGUF](https://huggingface.co/unsloth/Qwen3.5-27B-GGUF)
- [llama.cpp](https://github.com/ggerganov/llama.cpp)
- [LiteLLM](https://github.com/BerriAI/litellm)
- [Claude Code](https://github.com/anthropics/claude-code)
- [Claude Code Releases](https://github.com/anthropics/claude-code/releases)
- [Anthropic Skills](https://github.com/anthropics/skills)
- [Everything Claude Code](https://github.com/affaan-m/everything-claude-code)

## 备注

- 本方案适用于完全离线的环境
- 所有依赖都可以在有网络的机器下载后传输到离线环境
- Qwen3.5-27B 原生支持 thinking/non-thinking 模式切换
- 256K 上下文在 4090 上需要合理管理显存，建议配合 `--parallel 1` 使用
- 4090 上预计性能：~15-25 tokens/s（取决于上下文长度）
