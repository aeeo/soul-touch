#!/usr/bin/env node
/**
 * soul-touch 的独立 MCP 服务器（stdio）。
 * 单独跑：node mcp/server.mjs；清单：--list。
 */
import * as mod from './tools.mjs';
import { serveStdio, toolsOf } from './stdio.mjs';

await serveStdio({
  id: 'soul-touch',
  version: '0.1.1',
  instructions: 'macOS 触控板手势与四指窗口切换器的配置和只读状态。写操作会改本机配置，改前先读当前值与校验结果。',
  tools: toolsOf(mod),
});
