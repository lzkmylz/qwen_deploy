@echo off
REM Claude Code 启动脚本 (Windows, npm 方式)
REM 使用前请修改 <4090-IP> 为你的 4090 服务器 IP

set "NODE_DIR=%~dp0node-win"
set "PATH=%NODE_DIR%;%PATH%"
set "ANTHROPIC_API_KEY=sk-litellm-local"
set "ANTHROPIC_API_BASE=http://<4090-IP>:4000"

claude.cmd
