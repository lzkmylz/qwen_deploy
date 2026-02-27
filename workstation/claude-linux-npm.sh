#!/bin/bash
# Claude Code 启动脚本 (Linux, npm 方式)
# 使用前请修改 <4090-IP> 为你的 4090 服务器 IP

export PATH="$(dirname "$0")/node-linux/bin:$PATH"
export PATH="$(dirname "$0")/node_modules/.bin:$PATH"
export ANTHROPIC_API_KEY="sk-litellm-local"
export ANTHROPIC_API_BASE="http://<4090-IP>:4000"

claude "$@"
