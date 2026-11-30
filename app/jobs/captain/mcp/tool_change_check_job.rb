# The community edition has no MCP tools to review.
class Captain::Mcp::ToolChangeCheckJob < ApplicationJob
  queue_as :low

  def perform; end
end

Captain::Mcp::ToolChangeCheckJob.prepend_mod_with('Captain::Mcp::ToolChangeCheckJob')
