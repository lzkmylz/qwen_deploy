#!/bin/bash
# Claude Code 启动脚本 (Linux, 二进制方式)
# 使用前请修改 <4090-IP> 为你的 4090 服务器 IP

export ANTHROPIC_API_KEY="sk-litellm-local"
export ANTHROPIC_API_BASE="http://<4090-IP>:4000"

$(dirname "$0")/claude-binary/claude "$@"
