module Captain::Copilot::ToolCatalog
  READ_TOOLS = [
    Captain::Tools::Copilot::GetConversationService,
    Captain::Tools::Copilot::SearchConversationsService,
    Captain::Tools::Copilot::SummarizeConversationService,
    Captain::Tools::Copilot::GetContactService,
    Captain::Tools::Copilot::GetArticleService,
    Captain::Tools::Copilot::SearchArticlesService,
    Captain::Tools::Copilot::SearchContactsService,
    Captain::Tools::Copilot::SearchLinearIssuesService,
    Captain::Tools::Copilot::ListLabelsService,
    Captain::Tools::Copilot::ListAgentsService,
    Captain::Tools::Copilot::ListTeamsService,
    Captain::Tools::Copilot::ListCustomAttributesService,
    Captain::Tools::Copilot::DescribeSchemaService,
    Captain::Tools::Copilot::GetReportService,
    Captain::Tools::Copilot::GetAccountDirectoryService,
    Captain::Tools::Copilot::SearchChatwootDocsService
  ].freeze
end
