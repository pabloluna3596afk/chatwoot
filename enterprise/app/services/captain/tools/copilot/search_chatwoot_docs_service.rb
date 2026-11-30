# Searches the configured public product guide, a help center portal whose base URL Super Admin sets in COPILOT_PRODUCT_GUIDE_URL.
# Only the query text comes from the model. The host and path come from the config, and an article is fetched only
# when the search returned a link inside the configured portal.
class Captain::Tools::Copilot::SearchChatwootDocsService < Captain::Tools::BaseTool
  CONFIG_KEY = 'COPILOT_PRODUCT_GUIDE_URL'.freeze
  # With embedding search on, each locale's search returns at most five articles, sorted by their position in the guide
  # rather than by relevance, so the tool reads every article from both searches. The limit only matters for a portal
  # that uses text search, which can return many more.
  MAX_ARTICLES = 10
  # Long enough for the longest user guide articles, whose plan and comparison tables often sit near the end.
  MAX_ARTICLE_CHARACTERS = 15_000
  # One limit for the whole search. Most help center searches answer within a second, but in a week of production logs
  # about 1 in 100 took 13 to 15 seconds.
  SEARCH_TIMEOUT = 20
  UNREACHABLE_MESSAGE = 'Could not reach the product docs.'.freeze
  HTTP_ERRORS = [HTTParty::Error, SocketError, Timeout::Error, SystemCallError, OpenSSL::SSL::SSLError, URI::InvalidURIError,
                 JSON::ParserError].freeze

  class RequestError < StandardError; end

  def self.name
    'search_product_guide'
  end

  description 'Search the configured product guide for features, settings and channels. ' \
              'This guide is not the account plan or billing catalog. Returns matching articles and their links.'
  parameter :query, type: :string,
                    description: 'What the agent wants to know about using the support platform. Name only platform features and settings, ' \
                                 'and leave out names, contact details, message text and other customer or account data.',
                    required: true

  def execute(query:)
    return 'The product guide is not configured.' unless active?

    Timeout.timeout(SEARCH_TIMEOUT) { docs_text(query) }
  rescue RequestError, *HTTP_ERRORS => e
    Rails.logger.error("[Captain::Copilot] search_product_guide failed: #{e.class}")
    # An error result marks the step as failed in the panel, and the model still reads the message.
    { error: UNREACHABLE_MESSAGE }
  end

  def active?
    base_url.present?
  rescue RequestError, URI::InvalidURIError
    false
  end

  private

  # Articles outside the configured portal are dropped before the cut, so they never take the place of one that can be read.
  def docs_text(query)
    articles = search_results(query).select { |article| article_slug(article['link']) }.first(MAX_ARTICLES)
    return 'The product docs returned no articles.' if articles.empty?

    texts = articles.filter_map { |article| article_text(article) }
    raise RequestError, "none of the #{articles.size} articles could be read" if texts.empty?

    texts.join("\n---\n")
  end

  def base_url
    return @base_url if defined?(@base_url)

    configured = ENV.fetch(CONFIG_KEY) { GlobalConfig.get_value(CONFIG_KEY).to_s }.strip.delete_suffix('/')
    return @base_url = '' if configured.blank?

    uri = configured_uri(configured)
    match = uri.path.match(%r{\A(/hc/[^/]+)(?:/([^/]+))?\z})
    raise RequestError, 'Invalid product guide portal path' unless match

    @configured_locale = match[2]
    uri.path = match[1]
    @base_url = uri.to_s
  end

  def configured_uri(value)
    uri = URI.parse(value)
    valid = uri.is_a?(URI::HTTP) && uri.host.present? && uri.userinfo.nil? && uri.query.nil? && uri.fragment.nil?
    raise RequestError, 'Invalid product guide URL' unless valid

    uri
  end

  # The account's own locale first, then the portal's default locale, alternating so both languages appear in the top results.
  def search_results(query)
    locales = [@assistant.account.locale, default_locale].compact_blank.uniq
    result_lists = locales.map { |locale| search(locale, query) }
    longest = result_lists.map(&:size).max
    Array.new(longest) { |index| result_lists.map { |list| list[index] } }.flatten.compact.uniq { |article| article['link'] }
  end

  def default_locale
    base_url
    @configured_locale || get_json("#{base_url}/#{ERB::Util.url_encode(@assistant.account.locale)}.json").dig('meta', 'default_locale')
  end

  def search(locale, query)
    get_json("#{base_url}/#{ERB::Util.url_encode(locale)}/articles.json", query: { query: query }).fetch('payload', [])
  end

  def article_text(article)
    url = "#{base_url}/articles/#{ERB::Util.url_encode(article_slug(article['link']))}"
    body = get("#{url}.md").to_s.truncate(MAX_ARTICLE_CHARACTERS, separator: ' ')
    "Title: #{article['title']}\nURL: #{url}\n\n#{body}"
  # One article that fails to load does not discard the others. The SEARCH_TIMEOUT limit raises an exception that is
  # not a Timeout::Error, so it still ends the whole search.
  rescue RequestError, *HTTP_ERRORS => e
    Rails.logger.error("[Captain::Copilot] search_product_guide skipped an article: #{e.class}")
    nil
  end

  # The search returns links such as /hc/<portal>/articles/<slug>. Anything outside the configured portal is not fetched.
  def article_slug(link)
    prefix = "#{URI.parse(base_url).path}/articles/"
    return unless link.to_s.start_with?(prefix)

    slug = CGI.unescape(link.delete_prefix(prefix))
    slug if slug.present? && slug.exclude?('/') && slug.exclude?('\\') && slug.exclude?("\0") && %w[. ..].exclude?(slug)
  end

  def get_json(url, query: nil)
    JSON.parse(get(url, query: query))
  end

  def get(url, query: nil)
    # Net::HTTP retries a timed out GET once by default, and the help center keeps running the first search.
    response = HTTParty.get(url, query: query, max_retries: 0, follow_redirects: false, timeout: SEARCH_TIMEOUT)
    raise RequestError, "#{url} returned #{response.code}" unless response.success?

    response.body
  end
end
