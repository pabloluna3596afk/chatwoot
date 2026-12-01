class Payphone::ReturnTelemetry
  def self.filter(event)
    request = event.request
    return event unless request && request.url.to_s.split('?').first.to_s.end_with?('/payphone/response')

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
