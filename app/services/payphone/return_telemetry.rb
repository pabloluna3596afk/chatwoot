class Payphone::ReturnTelemetry
  def self.filter(event)
    request = event.request
    return event unless request

    path = ActionDispatch::Journey::Router::Utils.normalize_path(URI.parse(request.url.to_s).path)
    return event unless path.match?(%r{\A/payphone/response(?:\.[^/.?]+)?\z})

    # The public return may contain an untrusted ctoken. Do not retain its query,
    # headers (including Referer), body or navigation breadcrumbs in Sentry.
    request.url = request.url.split('?').first
    request.query_string = nil
    request.data = nil
    request.headers = {}
    request.cookies = {}
    request.env = {}
    event.breadcrumbs = nil
    event
  end
end
