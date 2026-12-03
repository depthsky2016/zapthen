import Foundation
import ItemsCore

// zapthen-mcp：Zapthen 的本机 AI 接口（MCP，stdio）。放在 Zapthen.app/Contents/Helpers/ 里，由 Claude Code、Claude 桌面版等 AI 客户端按配置启动。
// 数据库默认是 Zapthen 的正式库，环境变量 ZAPTHEN_DB 可指到别处（测试用）。stdout 只输出 JSON-RPC，日志一律不写。
setvbuf(stdout, nil, _IOLBF, 0)
let server = MCPServer(dbPath: MCPServer.defaultDBPath())
while let line = readLine(strippingNewline: true) {
    if let out = server.handle(line: line) {
        print(out)
        fflush(stdout)
    }
}
