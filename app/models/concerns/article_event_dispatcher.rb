module ArticleEventDispatcher
  extend ActiveSupport::Concern
  include Events::Types

  included do
    after_create_commit :dispatch_create_event
    after_update_commit :dispatch_update_event
    after_destroy_commit :dispatch_destroy_event
  end

  def webhook_data
    {
      account: account.webhook_data,
      author: author.try(:webhook_data),
      category: category.try(:webhook_data),
      content: content,
      created_at: created_at,
      description: description,
      id: id,
      locale: locale,
      meta: meta,
      portal: portal.webhook_data,
      position: position,
      slug: slug,
      status: status,
      title: title,
      updated_at: updated_at,
      views: views
    }
  end

  private

  # Snapshot public data before the async dispatcher can reload a later draft/archive.
  def dispatch_create_event
    return unless article_webhook_enabled?

    Rails.configuration.dispatcher.dispatch(ARTICLE_CREATED, Time.zone.now, article_data: webhook_data)
  end

  def dispatch_update_event
    return dispatch_unpublish_event if unpublished_by_last_save?
    return unless article_webhook_enabled?

    changed_attributes = previous_changes.except('draft_title', 'draft_content')
    return if changed_attributes.except('position', 'updated_at').empty?

    # Previous values on first publication may contain unpublished text.
    changed_attributes = changed_attributes.slice('status') if saved_change_to_status? && status_before_last_save != 'published'
    Rails.configuration.dispatcher.dispatch(ARTICLE_UPDATED, Time.zone.now, article_data: webhook_data, changed_attributes: changed_attributes)
  end

  # Subscribers keep a public copy, so tell them when it stops being public, without any text.
  def dispatch_unpublish_event
    return unless account&.feature_enabled?('help_center_article_webhooks')

    article_data = { id: id, account: account.webhook_data, portal: portal.webhook_data, slug: slug, status: status }
    changed_attributes = { 'status' => [status_before_last_save, status] }
    Rails.configuration.dispatcher.dispatch(ARTICLE_UPDATED, Time.zone.now, article_data: article_data, changed_attributes: changed_attributes)
  end

  def unpublished_by_last_save?
    saved_change_to_status? && status_before_last_save == 'published' && !published?
  end

  def dispatch_destroy_event
    return unless portal.present? && article_webhook_enabled?

    Rails.configuration.dispatcher.dispatch(ARTICLE_DELETED, Time.zone.now, article_data: webhook_data)
  end

  def article_webhook_enabled?
    published? && account&.feature_enabled?('help_center_article_webhooks')
  end
end
