import { createMcpHandler, McpServer } from "@modelcontextprotocol/server";
import type { z } from "zod";
import type { UserDO } from "../core/user-durable-object";

export type Tool<Input extends z.ZodObject = z.ZodObject> = {
  name: string;
  title: string;
  description: string;
  input: Input;
  annotations: { readOnlyHint: true } | { destructiveHint: boolean };
  run(input: z.output<Input>): Promise<unknown>;
};

const INSTRUCTIONS =
  "Times are wall-clock times in the user's calendar time zone: YYYY-MM-DD for a day, YYYY-MM-DDTHH:MM for a moment. " +
  "An all-day event ends on the day after its last day. A to-do is not on the calendar until schedule_todo gives it a time block.";

const LOCKED_TODOS = "The user's to-dos are encrypted on their devices, so there are no to-do tools here.";

export class McpTools {
  private readonly handler = createMcpHandler(() => this.server(), { responseMode: "json" });

  constructor(private readonly user: UserDO) {}

  static tool<Input extends z.ZodObject>(tool: Tool<Input>): Tool {
    return tool;
  }

  serve(request: Request): Promise<Response> {
    return this.handler.fetch(request);
  }

  private server(): McpServer {
    const locked = this.user.records.key() !== null;
    const server = new McpServer({ name: "moneta", version: "1" }, { instructions: locked ? `${INSTRUCTIONS} ${LOCKED_TODOS}` : INSTRUCTIONS });
    for (const tool of [...this.user.calendar.tools, ...(locked ? [] : this.user.todos.tools)]) {
      const config = { title: tool.title, description: tool.description, inputSchema: tool.input, annotations: tool.annotations };
      server.registerTool(tool.name, config, async (input) => ({ content: [{ type: "text", text: JSON.stringify(await tool.run(input)) }] }));
    }
    return server;
  }
}
