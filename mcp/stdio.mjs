/**
 * 插件宿主 SDK：把一个项目的 mcp/tools.mjs 变成能单独跑的 stdio MCP 服务器。
 *
 * 使用官方 MCP SDK 启动独立的 stdio 服务。
 *   node mcp/server.mjs            # stdio MCP，任何客户端可接
 *   node mcp/server.mjs --list     # 只打印工具名与描述，给生成器/自检用
 *
 * stdout 属于协议，日志一律走 stderr。
 */

function toContent(value) {
  if (typeof value === 'string') return [{ type: 'text', text: value }];
  if (value && typeof value === 'object' && Array.isArray(value.content)) return value.content;
  return [{ type: 'text', text: JSON.stringify(value, null, 2) }];
}

function errorText(e) {
  return JSON.stringify({ error: (e && e.message) || String(e), status: (e && e.status) || 400 });
}

/** 兼容 `export const tools` 与 `export default { tools }` 两种写法。 */
export function toolsOf(mod) {
  if (Array.isArray(mod && mod.tools)) return mod.tools;
  if (mod && mod.default && Array.isArray(mod.default.tools)) return mod.default.tools;
  return [];
}

export async function serveStdio({ id, serverName, version = '0.1.1', instructions = '', tools = [], onShutdown }) {
  if (!id) throw new Error('serveStdio: 缺 id');
  const list = (Array.isArray(tools) ? tools : []).filter((t) => {
    const ok = t && typeof t.name === 'string' && typeof t.handler === 'function';
    if (!ok) process.stderr.write(`[${id}] 工具定义不完整，跳过：${(t && t.name) || '(no name)'}\n`);
    return ok;
  });

  const argv = process.argv.slice(2);
  if (argv.includes('--call')) {
    const name = argv[argv.indexOf('--call') + 1];
    const tool = list.find((t) => t.name === name);
    if (!tool) {
      process.stderr.write(`[${id}] 没有这个工具：${name}\n`);
      process.exit(1);
    }
    const raw = argv.includes('--args') ? argv[argv.indexOf('--args') + 1] : '{}';
    try {
      const out = await tool.handler(JSON.parse(raw));
      process.stdout.write(JSON.stringify(toContent(out), null, 2) + '\n');
    } catch (e) {
      process.stderr.write(`[${id}] ${name} 失败：${e.message}\n`);
      process.exit(1);
    }
    return;
  }
  if (argv.includes('--list')) {
    process.stdout.write(
      JSON.stringify(
        list.map((t) => ({ name: t.name, description: t.description || '', inputSchema: t.inputSchema })),
        null,
        2,
      ) + '\n',
    );
    return;
  }

  let McpServer, fromJsonSchema, StdioServerTransport;
  try {
    ({ McpServer, fromJsonSchema } = await import('@modelcontextprotocol/server'));
    ({ StdioServerTransport } = await import('@modelcontextprotocol/server/stdio'));
  } catch (e) {
    process.stderr.write(
      `[${id}] 协议依赖没装好：${e.code || e.message}\n` +
        `[${id}] 在本仓库根跑一次：npm ci\n`,
    );
    process.exit(1);
  }

  let closing = false;
  const shutdown = async (code = 0) => {
    if (closing) return;
    closing = true;
    try {
      if (typeof onShutdown === 'function') await onShutdown();
    } catch (e) {
      process.stderr.write(`[${id}] 退出清理失败：${e.message}\n`);
    }
    process.exit(code);
  };
  // 父进程断开 stdio 时（工作台/客户端退出）也走清理，避免把子进程留在后台。
  process.stdin.on('end', () => shutdown(0));
  for (const sig of ['SIGTERM', 'SIGINT']) process.on(sig, () => shutdown(0));

  const server = new McpServer({ name: serverName || id, version }, { instructions });
  for (const t of list) {
    server.registerTool(
      t.name,
      {
        description: t.description || '',
        inputSchema: fromJsonSchema(t.inputSchema || { type: 'object', properties: {} }),
      },
      async (args) => {
        try {
          return { content: toContent(await t.handler(args || {})) };
        } catch (e) {
          return { content: [{ type: 'text', text: errorText(e) }], isError: true };
        }
      },
    );
  }
  await server.connect(new StdioServerTransport());
  process.stderr.write(`[${id}] 已就绪，挂载 ${list.length} 个工具\n`);
}
