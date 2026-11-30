class Captain::Tools::Copilot::DisplayService < Captain::Tools::Copilot::WorkflowTool
  def self.name
    'display'
  end
  description 'Read a saved collection or review findings as a paginated table with links and coverage. Use the table verbatim in the chat ' \
              "response. With messages, read a conversation collection's first and latest customer messages instead. They are for " \
              'you to read before deciding on a review, not to repeat in the chat response.'
  parameters type: 'object', required: %w[saved_set_id], additionalProperties: false,
             properties: {
               saved_set_id: { type: 'integer', minimum: 1, description: 'ID of a collection or review' },
               page: { type: 'integer', minimum: 1, description: 'Result page starting at 1' },
               matched_only: { type: 'boolean', description: 'For a review, only show matched findings' },
               messages: { type: 'boolean', description: 'For a conversation collection, show customer messages' }
             }

  def execute(saved_set_id:, **options)
    saved_set = run.copilot_thread.saved_set(saved_set_id)
    page = options.fetch(:page, 1)
    return Captain::Copilot::MessagesView.new(saved_set).page(page) if options[:messages]

    Captain::Copilot::ResultTable.new(saved_set).page(page, matched_only: options.fetch(:matched_only, false))
  end
end
