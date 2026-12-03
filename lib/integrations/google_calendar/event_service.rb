class Integrations::GoogleCalendar::EventService
  INVITATION_REFRESH_LIMIT = 5
  INVITATION_REFRESH_EVERY = 5.minutes

  class SlotBusy < StandardError
    attr_reader :conflict

    def initialize(reason: 'overlap', summary: nil, start: nil, end_at: nil, created_by: nil)
      @conflict = {
        reason: reason,
        summary: summary,
        start: start,
        end: end_at,
        created_by: created_by
      }.compact
      super('slot_busy')
    end
  end

  class MissingDeleteNote < StandardError; end
  class CalendarNotEnabled < StandardError; end
  class InvalidRange < StandardError; end
  class OutsideHours < StandardError; end
  class InvalidAppointmentStatus < StandardError; end
  class EventCancelled < StandardError; end
  class ContactMismatch < StandardError; end

  class EventLocked < StandardError
    attr_reader :holder_name

    def initialize(holder_name)
      @holder_name = holder_name
      super("locked:#{holder_name}")
    end
  end

  def initialize(account:, user:, connection:)
    @account = account
    @user = user
    @connection = connection
  end

  # Falls back to the hardcoded default only for accounts that never set a
  # reporting timezone — real accounts should configure Settings → Reports.
  def account_timezone
    Integrations::GoogleCalendar::Timezone.for(account).tzinfo.name
  end

  def list(calendar_id:, time_min:, time_max:)
    ensure_calendar_enabled!(calendar_id)
    google_events = client.list_events(calendar_id: calendar_id, time_min: time_min, time_max: time_max)
    google_ids = google_events.map { |event| event['id'] }
    locals = local_records_by_google_id(google_ids)
    google_events.each do |event|
      record = locals[event['id']]
      record&.with_lock { sync_google_drift!(event, record) }
    end
    live = google_events.map { |event| visibility.call(serialize(event, locals[event['id']], calendar_id), locals[event['id']]) }
    live + discarded_in_range(calendar_id, time_min, time_max, google_ids)
  end

  # Free slots inside the calendar's configured hours, back to back, in the account timezone.
  # A slot is free when no kept local event and no busy Google event overlaps it (same rules
  # ensure_slot_available! applies at booking time), and it respects the minimum notice.
  # Slots follow the calendar hours back to back (`step_minutes` defaults to the duration); a smaller step also offers the
  # times in between (a 30 minute appointment at 10:15).
  def available_slots(calendar_id:, from:, to:, duration: 30, min_notice_minutes: 0, step_minutes: nil) # rubocop:disable Metrics/AbcSize, Metrics/ParameterLists
    ensure_calendar_enabled!(calendar_id)
    zone = Time.find_zone!(account_timezone)
    range_start = from.in_time_zone(zone)
    range_end = to.in_time_zone(zone)
    raise InvalidRange if range_end <= range_start || duration.to_i <= 0

    earliest = [range_start, Time.current.in_time_zone(zone) + min_notice_minutes.to_i.minutes].max
    busy = busy_intervals(calendar_id, range_start, range_end)
    slots_in_hours(calendar_id, zone, range_start, range_end, duration.to_i.minutes, (step_minutes || duration).to_i.minutes)
      .select { |slot_start, slot_end| slot_start >= earliest && !slot_busy?(busy, slot_start, slot_end) }
      .map { |slot_start, slot_end| { start: slot_start.iso8601, end: slot_end.iso8601 } }
  end

  # Whether the appointment is on a working day and inside the calendar hours.
  def within_hours?(calendar_id, start_at, end_at)
    zone = Time.find_zone!(account_timezone)
    local_start = start_at.in_time_zone(zone)
    local_end = end_at.in_time_zone(zone)
    calendar = calendar_settings(calendar_id)
    same_day = local_start.to_date == local_end.to_date
    inside = local_start.seconds_since_midnight >= calendar.hour_start * 3600 &&
             local_end.seconds_since_midnight <= calendar.hour_end * 3600
    same_day && inside && calendar.works_on?(local_start.wday)
  end

  # The event as Google has it now (attendees included).
  def google_event_for(record)
    client.get_event(calendar_id: record.external_calendar_id, event_id: record.google_event_id)
  end

  # A single remote snapshot per attempt. Failures other than a confirmed absence propagate;
  # callers must not send from the old local snapshot when Google cannot be checked.
  def reconcile!(record)
    record.with_lock do
      return record if record.discarded?

      begin
        sync_google_drift!(google_event_for(record), record)
      rescue Integrations::GoogleCalendar::Client::Error => e
        raise unless [404, 410].include?(e.code.to_i)

        cancel_from_google!(record)
      end
    end
    record
  end

  # The customer cancelled with the button of the confirmation template: the Google event goes and the appointment is
  # cancelled like a person would cancel it, with the customer as the source. A Google failure other than a confirmed
  # absence propagates so the caller can leave the appointment untouched.
  def cancel_by_customer!(record)
    record.with_lock do
      return record if record.discarded?

      delete_in_google(record)
      record.update!(deleted_at: Time.current, appointment_status: 'cancelled', idempotency_key: nil)
      record.activities.create!(account: account, user: nil, action: 'deleted', details: { 'source' => 'customer' })
    end
    record
  end

  # Reads the invite answer of an appointment from Google and keeps it. A failure leaves what was known.
  def refresh_invitation_status!(record)
    record.with_lock { sync_invitation_status!(google_event_for(record), record) unless record.discarded? }
    record
  rescue StandardError => e
    Rails.logger.warn("Google Calendar invitation refresh failed for event #{record.id}: #{e.class} #{e.message}")
    record
  end

  # Keeps the invite answers of the upcoming appointments of a panel fresh: a few at a time, and each one at most every
  # few minutes (a customer answers by email, Google does not tell us).
  def self.refresh_upcoming_invitations(account, scope, user: nil)
    scope.kept.where(start_at: Time.current..).where(invitation_status: [nil, 'needs_action', 'tentative'])
         .includes(:calendar_connection).order(:start_at).limit(INVITATION_REFRESH_LIMIT).each do |record|
      next unless record.calendar_connection.is_active?

      key = "calendar_invitation_refresh:#{record.id}"
      next if Rails.cache.exist?(key)

      Rails.cache.write(key, true, expires_in: INVITATION_REFRESH_EVERY)
      new(account: account, user: user, connection: record.calendar_connection).refresh_invitation_status!(record)
    end
  end

  def self.conversation_payloads(conversation)
    conversation.account.calendar_events
                .where(conversation_id: conversation.id)
                .includes(:created_by, :updated_by, :deleted_by, :contact, :conversation, :calendar_connection, activities: :user)
                .order(Arel.sql('deleted_at NULLS FIRST'), start_at: :asc)
                .map { |record| payload_from_record(record) }
  end

  # rubocop:disable Metrics/ParameterLists
  def self.contact_payloads(account, contact_id, calendar_id: nil, connection_id: nil, time_min: nil, time_max: nil, user: nil)
    scope = account.calendar_events
                   .kept
                   .where(contact_id: contact_id)
                   .includes(:created_by, :updated_by, :deleted_by, :contact, :conversation, :calendar_connection, activities: :user)
    scope = scope.where(external_calendar_id: calendar_id) if calendar_id.present?
    scope = scope.where(calendar_connection_id: connection_id) if connection_id.present?
    if time_min.present? && time_max.present?
      scope = scope.where('start_at < ? AND end_at > ?', Time.iso8601(time_max), Time.iso8601(time_min))
    end
    visibility = Calendar::EventVisibility.new(account: account, user: user)
    scope.order(start_at: :asc).map { |record| visibility.call(payload_from_record(record), record) }
  end
  # rubocop:enable Metrics/ParameterLists

  def list_for_contact(contact_id:, calendar_id: nil, time_min: nil, time_max: nil)
    self.class.contact_payloads(
      account,
      contact_id,
      calendar_id: calendar_id,
      time_min: time_min,
      time_max: time_max,
      user: user
    )
  end
  alias list_by_contact list_for_contact

  def self.payload_from_record(record)
    {
      id: record.google_event_id,
      verified: record.calendar_connection.is_active?,
      summary: record.summary.presence || I18n.t('integration_apps.calendars.untitled'),
      start: record.start_at&.iso8601,
      end: record.end_at&.iso8601,
      all_day: false,
      html_link: record.html_link,
      etag: record.etag,
      deleted: record.discarded?,
      deleted_note: deleted_note_for(record),
      connection_id: record.calendar_connection_id,
      calendar_id: record.external_calendar_id,
      created_by: record.created_by && { id: record.created_by.id, name: record.created_by.name },
      creator: creator_payload(record),
      updated_by: record.updated_by && { id: record.updated_by.id, name: record.updated_by.name },
      deleted_by: record.deleted_by && { id: record.deleted_by.id, name: record.deleted_by.name },
      contact: record.contact && { id: record.contact.id, name: record.contact.name, email: record.contact.email },
      conversation: record.conversation && { id: record.conversation.display_id },
      bot_followup_policy: record.bot_followup_policy.presence || {},
      appointment_status: record.appointment_status.presence || 'none',
      invitation_status: record.invitation_status,
      booking_source: record.booking_source.presence || 'manual',
      origin: origin_payload(record),
      activities: serialize_activities(record)
    }
  end

  # Where the appointment was born, for the logo the panels show: the channel of the conversation it was booked from, the CRM
  # for what a person created without a conversation, and the calendar for what only exists there (read in by the sync).
  def self.origin_payload(record)
    return if record.blank?

    origin = origin_source(record)
    origin.merge(by_captain: record.booking_source == 'ai')
  end

  def self.origin_source(record)
    inbox = record.conversation&.inbox
    return { type: 'conversation', channel_type: inbox&.channel_type, inbox_name: inbox&.name } if record.conversation.present?
    return { type: 'crm' } if record.created_by_id.present?

    { type: 'google' }
  end

  # What the invited customer answered, from the attendee's responseStatus (the organizer and the calendar itself are not
  # the customer). nil without attendees or with an answer we do not know.
  def self.invitation_status_from(google_event)
    attendee = customer_attendees(google_event).first
    status = attendee&.dig('responseStatus').to_s.underscore
    status if CalendarEvent::INVITATION_STATUSES.include?(status)
  end

  def self.customer_attendees(google_event)
    Array(google_event['attendees']).reject { |item| item['self'] || item['organizer'] || item['resource'] }
  end

  # Who made the appointment, for the avatar the panels show: the assistant (with its photo) for what Captain booked,
  # the person otherwise.
  def self.creator_payload(record)
    return if record.blank?
    return record.booking_actor.symbolize_keys if record.booking_actor.present?

    record.ai_booked? ? captain_creator_payload(record) : user_creator_payload(record.created_by)
  end

  def self.captain_creator_payload(record)
    assistant = record.conversation&.inbox&.try(:captain_assistant)
    { type: 'captain', name: assistant&.name || 'Captain', thumbnail: assistant&.avatar_or_default_url }
  end

  def self.user_creator_payload(person)
    person && { type: 'user', id: person.id, name: person.name, thumbnail: person.avatar_url }
  end

  def self.serialize_activities(record)
    return [] if record.blank?

    record.activities.sort_by(&:created_at).reverse.first(20).map do |activity|
      {
        id: activity.id,
        action: activity.action,
        created_at: activity.created_at.iso8601,
        user: activity.user && { id: activity.user.id, name: activity.user.name },
        details: activity.details
      }
    end
  end

  def self.deleted_note_for(record)
    return if record.blank?

    record.activities.sort_by(&:created_at).reverse.find { |item| item.action == 'deleted' }&.details&.[]('note').presence
  end

  # All booking actors respect the configured availability, including API-token callers.
  def create(params, enforce_hours: true)
    people = authorized_people!(params)
    validate_appointment_status!(params, creating: true)
    meet_requested = ActiveModel::Type::Boolean.new.cast(params[:include_meet])
    raise Whatsapp::TemplateComponentsBuilder::Invalid, 'invalid_input' if actor_user && meet_requested && params[:send_google_invitation] != true

    calendar_id = params[:calendar_id]
    ensure_calendar_enabled!(calendar_id)
    start_at, end_at = parse_range(params)
    existing = existing_booking(params, start_at, end_at)
    ensure_within_hours!(calendar_id, start_at, end_at) if enforce_hours && !existing
    with_booking_lock(calendar_id) do
      existing = existing_booking(params, start_at, end_at)
      return recover_booking!(existing) if existing

      ensure_slot_available!(calendar_id, start_at, end_at)
      @booking_lock.assert_owned!
      release_discarded_idempotency_key!(params[:idempotency_key])
      create_booking!(params, start_at, end_at, people)
    end
  end

  def update(event_id, params, enforce_hours: true, require_local: false)
    calendar_id = params[:calendar_id]
    ensure_calendar_accessible!(calendar_id)
    record = local_owner(event_id, calendar_id, required: require_local)
    people = authorized_people!(params, record: record)
    raise EventCancelled if record&.discarded? && params[:appointment_status] != 'cancelled'

    validate_appointment_status!(params, record: record)
    return destroy(event_id, params.merge(require_local: require_local)) if params[:appointment_status] == 'cancelled'

    start_at, end_at = parse_range(params)
    ensure_lock!(event_id)
    with_booking_lock(calendar_id) do
      if slot_changed?(record, start_at, end_at)
        ensure_within_hours!(calendar_id, start_at, end_at) if enforce_hours
        ensure_slot_available!(calendar_id, start_at, end_at, except_event_id: event_id)
      end
      update_booking!(event_id, params, [start_at, end_at], record, people)
    end
  end

  def destroy(event_id, params)
    calendar_id = params[:calendar_id]
    ensure_calendar_accessible!(calendar_id)
    record = local_owner(event_id, calendar_id, required: params[:require_local])
    _, notice_conversation = cancellation_people!(record, params)
    ensure_lock!(event_id)
    note = params[:note].to_s.strip
    raise MissingDeleteNote if note.blank? && record&.deleted_at.nil?

    record ||= import_event_for_cancellation(calendar_id, event_id)
    client.delete_event(calendar_id: calendar_id, event_id: event_id, etag: params[:etag])
    if record.deleted_at.nil?
      cancel_local_event!(
        record, note,
        send_notice: params.fetch(:send_whatsapp_template, true),
        notice_conversation: notice_conversation || record.conversation
      )
    end
    Integrations::GoogleCalendar::EventLock.new(account_id: account.id, event_id: event_id).release(user)
    record.reload
    self.class.payload_from_record(record)
  end

  private

  attr_reader :account, :user, :connection

  def cancellation_people!(record, params)
    notice_params = if actor_user && record&.contact && params[:send_whatsapp_template] == true
                      params.merge(contact_id: record.contact_id, conversation_id: record.conversation&.display_id)
                    else
                      params
                    end
    authorized_people!(notice_params, record: record)
  end

  def visibility
    @visibility ||= Calendar::EventVisibility.new(account: account, user: user)
  end

  def import_event_for_cancellation(calendar_id, event_id)
    event = client.get_event(calendar_id: calendar_id, event_id: event_id)
    connection.calendar_events.new(
      account: account, external_calendar_id: calendar_id, google_event_id: event_id,
      summary: event['summary'], start_at: parse_google_time(event['start']), end_at: parse_google_time(event['end']),
      html_link: event['htmlLink'], etag: event['etag']
    )
  end

  def cancel_local_event!(record, note, send_notice: true, notice_conversation: record.conversation)
    was_cancelled = record.discarded?
    attrs = { deleted_at: Time.current, appointment_status: 'cancelled', idempotency_key: nil }
    attrs[:deleted_by] = actor_user if actor_user
    attrs[:updated_by] = actor_user if actor_user
    CalendarEvent.transaction do
      record.update!(attrs)
      record_activity!(record, 'deleted', activity_details_from(record).merge('note' => note))
    end
    notify_conversation!(record.conversation, :event_deleted, record)
    send_cancellation_notice!(record, notice_conversation) if send_notice && !was_cancelled
  end

  # Captain may mutate only a kept local appointment. The dashboard can also import Google-only events.
  def local_owner(event_id, calendar_id, required:)
    records = connection.calendar_events.where(external_calendar_id: calendar_id)
    required ? records.kept.find_by!(google_event_id: event_id) : records.find_by(google_event_id: event_id)
  end

  def client
    @client ||= begin
      token = Integrations::GoogleCalendar::TokenService.new(connection: connection).access_token
      Integrations::GoogleCalendar::Client.new(token)
    end
  end

  def create_booking!(params, start_at, end_at, people)
    calendar_id = params[:calendar_id]
    contact, conversation = people
    summary = params[:summary].presence || I18n.t('integration_apps.calendars.default_title')
    invitation = invitation_for(params, start_at, [contact, conversation], summary: summary)
    attributes = google_event_attributes(params, [start_at, end_at], [contact, conversation], summary: summary, invitation: invitation)
    attributes[:attendee_email] = nil if actor_user && params[:send_google_invitation] != true
    @booking_lock.assert_owned!
    google_event = client.create_event(**attributes)
    # Preserve the result of an already submitted POST even if its lease expired
    # during I/O. This records the remote reservation; it cannot undo that POST.
    record = upsert_local!(
      google_event, calendar_id, contact, conversation,
      creating: true, idempotency_key: params[:idempotency_key], params: params
    )
    finish_booking!(params, record, google_event, invitation, 'created')
  end

  def update_booking!(event_id, params, range, record, people)
    calendar_id = params[:calendar_id]
    contact, conversation = people
    summary = params[:summary].presence || I18n.t('integration_apps.calendars.default_title')
    invitation = invitation_for(params, range.first, [contact, conversation], summary: summary, record: record)
    attributes = google_event_attributes(params, range, [contact, conversation], summary: summary, invitation: invitation)
    @booking_lock.assert_owned!
    google_event = client.update_event(**attributes, event_id: event_id, etag: params[:etag])
    record = upsert_local!(google_event, calendar_id, contact, conversation, creating: false, params: params)
    finish_booking!(params, record, google_event, invitation, 'updated')
  end

  def finish_booking!(params, record, google_event, invitation, event_name)
    moved = event_name == 'updated' && record.saved_changes.keys.intersect?(%w[start_at end_at])
    @booking_lock.assert_owned!
    google_event = complete_meet_link(record.external_calendar_id, google_event, invitation)
    @booking_lock.assert_owned!
    record.update!(etag: google_event['etag']) if record.etag != google_event['etag']
    @booking_lock.assert_owned!
    notify_conversation!(record.conversation, "event_#{event_name}".to_sym, record)
    @booking_lock.assert_owned!
    notice_result = notify_contact_or_bot!(params, record.conversation, record, google_event, moved ? 'rescheduled' : event_name)
    payload = serialize(google_event, record, record.external_calendar_id)
    notice_result.is_a?(Hash) ? payload.merge(customer_notice: notice_result) : payload
  end

  def google_event_attributes(params, range, people, summary:, invitation:)
    start_at, end_at = range
    contact, conversation = people
    {
      calendar_id: params[:calendar_id],
      summary: summary,
      start_at: start_at,
      end_at: end_at,
      description: invitation[:text],
      extended_properties: private_properties(contact, conversation),
      include_meet: ActiveModel::Type::Boolean.new.cast(params[:include_meet]),
      attendee_email: params[:attendee_email].presence || contact&.email,
      timezone: account_timezone
    }
  end

  def validate_appointment_status!(params, record: nil, creating: false)
    return unless params.key?(:appointment_status)

    status = params[:appointment_status]
    raise InvalidAppointmentStatus unless status.is_a?(String) && CalendarEvent::APPOINTMENT_STATUSES.include?(status)
    raise InvalidAppointmentStatus if status == 'cancelled' && creating

    validate_rescheduled_status!(params, record) if status == 'rescheduled'
  end

  def validate_rescheduled_status!(params, record)
    return if record && (record.appointment_status == 'rescheduled' || slot_changed?(record, *parse_range(params)))

    raise InvalidAppointmentStatus
  end

  def ensure_calendar_enabled!(calendar_id)
    raise CalendarNotEnabled unless connection.is_active? && connection.calendar_enabled?(calendar_id)
  end

  def ensure_calendar_accessible!(calendar_id)
    raise CalendarNotEnabled unless connection.is_active? && connection.connection_calendars.exists?(external_id: calendar_id)
  end

  def ensure_lock!(event_id)
    result = Integrations::GoogleCalendar::EventLock.new(account_id: account.id, event_id: event_id).acquire(user)
    raise EventLocked, result.dig(:holder, 'name') unless result[:ok]
  end

  def with_booking_lock(calendar_id)
    @booking_lock = Integrations::GoogleCalendar::BookingLock.new(account_id: account.id, calendar_id: calendar_id)
    raise SlotBusy.new(reason: 'in_progress') unless @booking_lock.acquire

    yield
  rescue Integrations::GoogleCalendar::BookingLock::Lost
    raise SlotBusy.new(reason: 'in_progress')
  ensure
    @booking_lock&.release
    @booking_lock = nil
  end

  def ensure_slot_available!(calendar_id, start_at, end_at, except_event_id: nil)
    local = overlapping_local(calendar_id, start_at, end_at, except_event_id)
    raise_slot_busy_from_local(local) if local

    google_event = overlapping_google(calendar_id, start_at, end_at, except_event_id)
    raise_slot_busy_from_google(google_event) if google_event
  end

  def calendar_settings(calendar_id)
    connection.connection_calendars.find_by!(external_id: calendar_id)
  end

  def ensure_within_hours!(calendar_id, start_at, end_at)
    raise OutsideHours unless within_hours?(calendar_id, start_at, end_at)
  end

  # Every back-to-back slot of `duration` that fits in the calendar hours of each day in the range.
  def slots_in_hours(calendar_id, zone, range_start, range_end, duration, step) # rubocop:disable Metrics/AbcSize, Metrics/ParameterLists
    calendar = calendar_settings(calendar_id)
    hour_start = calendar.hour_start
    hour_end = calendar.hour_end
    (range_start.to_date..range_end.to_date).select { |date| calendar.works_on?(date.wday) }.flat_map do |date|
      day_start = zone.local(date.year, date.month, date.day, hour_start)
      day_end = zone.local(date.year, date.month, date.day, hour_end)
      starts = (0...((day_end - day_start) / step.to_i).floor).map { |index| day_start + (index * step.to_i) }
      starts.map { |slot_start| [slot_start, slot_start + duration.to_i] }
            .select { |_, slot_end| slot_end <= day_end && slot_end <= range_end }
    end
  end

  def busy_intervals(calendar_id, range_start, range_end)
    locals = connection.calendar_events.kept
                       .where(external_calendar_id: calendar_id)
                       .where('start_at < ? AND end_at > ?', range_end, range_start)
                       .to_a
    googles = client.list_events(calendar_id: calendar_id, time_min: range_start.iso8601, time_max: range_end.iso8601)
    { locals: locals, googles: googles }
  end

  def slot_busy?(busy, slot_start, slot_end)
    busy[:locals].any? { |record| local_overlap?(record, slot_start, slot_end) } ||
      busy[:googles].any? { |event| google_event_overlaps?(event, slot_start, slot_end, nil) }
  end

  def local_overlap?(record, slot_start, slot_end)
    return false if record.start_at.blank? || record.end_at.blank?

    record.start_at < slot_end && record.end_at > slot_start
  end

  def slot_changed?(record, start_at, end_at)
    return true if record.blank?

    times_differ?(record.start_at, start_at) || times_differ?(record.end_at, end_at)
  end

  def overlapping_local(calendar_id, start_at, end_at, except_event_id)
    scope = connection.calendar_events.kept
                      .where(external_calendar_id: calendar_id)
                      .where('start_at < ? AND end_at > ?', end_at, start_at)
                      .includes(:created_by)
    scope = scope.where.not(google_event_id: except_event_id) if except_event_id.present?
    scope.order(:start_at).first
  end

  def overlapping_google(calendar_id, start_at, end_at, except_event_id)
    client.list_events(
      calendar_id: calendar_id,
      time_min: start_at.iso8601,
      time_max: end_at.iso8601
    ).find { |event| google_event_overlaps?(event, start_at, end_at, except_event_id) }
  end

  def google_event_overlaps?(event, start_at, end_at, except_event_id)
    return false if except_event_id.present? && event['id'] == except_event_id
    return false if event['status'] == 'cancelled'
    return false if event['transparency'] == 'transparent'

    other_start = parse_google_time(event['start'])
    other_end = parse_google_time(event['end'])
    return false if other_start.blank? || other_end.blank?

    start_at < other_end && end_at > other_start
  end

  def raise_slot_busy_from_local(record)
    raise SlotBusy.new(
      reason: 'overlap',
      summary: record.summary,
      start: record.start_at&.iso8601,
      end_at: record.end_at&.iso8601,
      created_by: record.created_by && { name: record.created_by.name }
    )
  end

  def raise_slot_busy_from_google(event)
    local = connection.calendar_events.find_by(google_event_id: event['id'])
    raise SlotBusy.new(
      reason: 'overlap',
      summary: event['summary'].presence || local&.summary,
      start: parse_google_time(event['start'])&.iso8601,
      end_at: parse_google_time(event['end'])&.iso8601,
      created_by: local&.created_by && { name: local.created_by.name }
    )
  end

  def parse_range(params)
    zone = Time.find_zone!(account_timezone)
    start_at = Integrations::GoogleCalendar::Timezone.parse(params[:start].to_s, zone: zone)
    end_at = params[:end].present? ? Integrations::GoogleCalendar::Timezone.parse(params[:end].to_s, zone: zone) : start_at + 30.minutes
    raise InvalidRange if start_at.blank? || end_at <= start_at

    [start_at, end_at]
  rescue ArgumentError
    raise InvalidRange
  end

  def authorized_people!(params, record: nil)
    authorize_conversation!(record&.conversation)
    conversation = find_conversation(params[:conversation_id])
    authorize_conversation!(conversation)
    contact = find_contact(params[:contact_id])
    raise ContactMismatch if contact && conversation && contact.id != conversation.contact_id

    conversation = notice_destination!(contact) || conversation if params[:send_whatsapp_template] == true

    [contact, conversation]
  end

  def notice_destination!(contact)
    return unless actor_user && contact

    conversation = Integrations::GoogleCalendar::NoticeDestination.new(account: account, user: user, contact: contact).resolve
    raise Whatsapp::TemplateComponentsBuilder::Invalid, 'invalid_input' unless conversation

    conversation
  end

  def authorize_conversation!(conversation)
    return if conversation.nil?

    account_user = account.account_users.find_by(user_id: user.id) if user.is_a?(User)
    Pundit.authorize({ user: user, account: account, account_user: account_user }, conversation, :show?)
  end

  def find_contact(contact_id)
    return if contact_id.blank?

    account.contacts.find(contact_id)
  end

  def find_conversation(display_id)
    return if display_id.blank?

    account.conversations.find_by!(display_id: display_id)
  end

  def private_properties(contact, conversation)
    {
      'inboxhub_account_id' => account.id.to_s,
      'inboxhub_user_id' => user.id.to_s,
      'inboxhub_contact_id' => contact&.id.to_s,
      'inboxhub_conversation_id' => conversation&.id.to_s
    }.compact_blank
  end

  # The invitation of an appointment: the text the agent wrote for it (kept with the appointment, it wins) or the account's
  # text, with the variables filled in. Creating or changing with `description` sets the agent's text, sending it empty
  # clears it; not sending it keeps what the appointment has. { text:, template:, values: }
  def invitation_for(params, start_at, people, summary:, record: nil)
    contact, conversation = people
    own = if params.key?(:description)
            params[:description].to_s.strip.presence
          else
            record&.invitation_text
          end
    template = own || Integrations::GoogleCalendar::InvitationText.template_for(account)
    values = Integrations::GoogleCalendar::InvitationText.values_for(
      account: account, start_at: start_at, timezone: account_timezone, contact: contact, conversation: conversation,
      agent_name: user.try(:available_name).presence || user.try(:name), summary: summary
    )
    { text: Integrations::GoogleCalendar::InvitationText.render_html(template, values), template: template, values: values, own: own }
  end

  # Google creates the Meet link with the event, so a text that holds {{enlace_meet}} is written again once it exists
  # (and only then: no second call otherwise).
  def complete_meet_link(calendar_id, google_event, invitation)
    link = meet_link(google_event)
    return google_event if link.blank? || !Integrations::GoogleCalendar::InvitationText.uses?(invitation[:template], 'enlace_meet')

    text = Integrations::GoogleCalendar::InvitationText.render_html(invitation[:template], invitation[:values].merge('enlace_meet' => link))
    return google_event if text == google_event['description']

    @booking_lock.assert_owned!
    result = google_event.merge(client.update_description(calendar_id: calendar_id, event_id: google_event['id'], description: text))
    @booking_lock.assert_owned!
    result
  rescue Integrations::GoogleCalendar::BookingLock::Lost
    raise
  rescue StandardError => e
    Rails.logger.warn("Google Calendar Meet description pending for #{google_event['id']}: #{e.class} #{e.message}")
    google_event
  end

  # An idempotent retry repairs the optional description from Google's current
  # event and the saved invitation, without another POST or duplicate messages.
  def recover_booking!(record)
    event = google_event_for(record)
    invitation = invitation_for({}, record.start_at, [record.contact, record.conversation], summary: record.summary, record: record)
    event = complete_meet_link(record.external_calendar_id, event, invitation)
    @booking_lock.assert_owned!
    record.update!(etag: event['etag']) if record.etag != event['etag']
    self.class.payload_from_record(record).merge(
      description: event['description'], meet_link: meet_link(event), invitation_text: record.invitation_text
    )
  end

  def upsert_local!(google_event, calendar_id, contact, conversation, creating:, idempotency_key: nil, params: {})
    conversation.save! if conversation&.new_record?
    record = connection.calendar_events.find_or_initialize_by(google_event_id: google_event['id'])
    was_new = record.new_record?
    before = snapshot(record) unless was_new
    attrs = {
      account: account,
      external_calendar_id: calendar_id,
      etag: google_event['etag'],
      summary: google_event['summary'],
      start_at: parse_google_time(google_event['start']),
      end_at: parse_google_time(google_event['end']),
      html_link: google_event['htmlLink'],
      invitation_status: self.class.invitation_status_from(google_event),
      contact: contact,
      conversation: conversation
    }
    attrs[:appointment_status] = params[:appointment_status].to_s if params[:appointment_status].present?
    if creating && actor_user
      confirmation_requested = send_to_contact?(params, conversation) ||
                               (params[:send_google_invitation] == true && (params[:attendee_email].presence || contact&.email).present?)
      attrs[:appointment_status] = confirmation_requested ? 'pending_confirmation' : 'confirmed'
    end
    attrs[:customer_reminder_status] = 'skipped_opt_out' if creating && actor_user && conversation.present? &&
                                                            !send_to_contact?(params, conversation)
    attrs[:appointment_status] = 'pending_confirmation' if attrs.fetch(:appointment_status, record.appointment_status) == 'rescheduled'
    attrs[:invitation_text] = params[:description].to_s.strip.presence if params.key?(:description)
    attrs[:updated_by] = actor_user if actor_user
    attrs[:idempotency_key] = idempotency_key if idempotency_key.present? && record.idempotency_key.blank?
    # actor_user is nil for bot/API-token requests (see actor_user comment below) —
    # reused here so a booking's AI origin is derived from the same signal that
    # already governs created_by, instead of trusting a client-supplied flag.
    attrs[:booking_source] = actor_user ? 'manual' : 'ai' if creating || was_new
    record.capture_booking_actor(user, creating: creating)
    record.assign_attributes(attrs)
    record.created_by ||= actor_user if actor_user && (creating || was_new)
    record.save!
    if was_new || creating
      record_activity!(record, 'created', activity_details_from(record))
    else
      details = diff_snapshots(before, snapshot(record))
      record_activity!(record, 'updated', details) if details.any?
    end
    record
  end

  def find_by_idempotency_key(key)
    return if key.blank?

    account.calendar_events.kept.find_by(idempotency_key: key)
  end

  # Keys identify one connection, calendar and interval. A collision must never confirm another booking.
  def existing_booking(params, start_at, end_at)
    record = find_by_idempotency_key(params[:idempotency_key])
    return unless record

    authorize_conversation!(record.conversation)
    raise InvalidRange if record.calendar_connection_id != connection.id || record.external_calendar_id != params[:calendar_id] ||
                          slot_changed?(record, start_at, end_at)

    record
  end

  # A cancelled booking no longer answers to its key (find_by_idempotency_key only sees kept rows), but rows
  # cancelled before destroy cleared the key still hold it and would fail the unique index after Google
  # already created the event. Free the key here, before any Google call.
  def release_discarded_idempotency_key!(key)
    return if key.blank?

    account.calendar_events.where('deleted_at IS NOT NULL OR appointment_status = ?', 'cancelled').where(idempotency_key: key)
           .update_all(idempotency_key: nil) # rubocop:disable Rails/SkipsModelValidations
  end

  # created_by/updated_by FKs point at users — AgentBot must not be assigned.
  def actor_user
    user.is_a?(User) ? user : nil
  end

  def discarded_in_range(calendar_id, time_min, time_max, google_ids)
    scope = connection.calendar_events
                      .where('deleted_at IS NOT NULL OR appointment_status = ?', 'cancelled')
                      .where(external_calendar_id: calendar_id)
                      .where(start_at: Time.iso8601(time_min)...Time.iso8601(time_max))
                      .includes(:created_by, :updated_by, :deleted_by, :contact, :conversation, :calendar_connection, activities: :user)
    scope = scope.where.not(google_event_id: google_ids) if google_ids.any?
    scope.map { |record| visibility.call(self.class.payload_from_record(record), record) }
  end

  def local_records_by_google_id(ids)
    connection.calendar_events
              .where(google_event_id: ids)
              .includes(:created_by, :updated_by, :deleted_by, :contact, :conversation, :calendar_connection, activities: :user)
              .index_by(&:google_event_id)
  end

  def sync_google_drift!(google_event, record)
    return if record.blank? || record.discarded?
    return cancel_from_google!(record) if google_event['status'] == 'cancelled'

    attributes = drift_attributes(google_event, record)
    details = diff_snapshots(snapshot(record), attributes)
    record.assign_attributes(attributes)
    record.save! if record.changed?
    record_activity!(record, 'moved_in_google', details) if details.present?
    sync_invitation_status!(google_event, record)
  end

  def drift_attributes(google_event, record)
    google_start = parse_google_time(google_event['start'])
    google_end = parse_google_time(google_event['end'])
    raise InvalidRange unless google_start && google_end && google_end > google_start

    {
      summary: google_event['summary'].presence || record.summary,
      start_at: google_start,
      end_at: google_end,
      etag: google_event['etag'],
      html_link: google_event['htmlLink'],
      invitation_status: self.class.invitation_status_from(google_event)
    }
  end

  def delete_in_google(record)
    client.delete_event(calendar_id: record.external_calendar_id, event_id: record.google_event_id, etag: nil)
  rescue Integrations::GoogleCalendar::Client::Error => e
    raise unless [404, 410].include?(e.code.to_i)
  end

  def cancel_from_google!(record)
    record.update!(deleted_at: Time.current, appointment_status: 'cancelled', idempotency_key: nil)
    record.activities.create!(account: account, user: nil, action: 'deleted', details: { 'source' => 'google' })
  end

  def sync_invitation_status!(google_event, record)
    return cancel_from_google!(record) if google_event['status'] == 'cancelled'

    status = self.class.invitation_status_from(google_event)
    record.update!(invitation_status: status) if record.invitation_status != status
    return unless status == 'accepted' && record.appointment_status == 'pending_confirmation' && self.class.customer_attendees(google_event).one?

    Calendar::CustomerConfirmation.new(record).perform(source: 'google')
  end

  def record_activity!(record, action, details = {})
    actor = action == 'moved_in_google' ? nil : actor_user
    record.activities.create!(account: account, user: actor, action: action, details: details)
  end

  def snapshot(record)
    {
      summary: record.summary,
      start_at: record.start_at,
      end_at: record.end_at,
      appointment_status: record.appointment_status
    }
  end

  def diff_snapshots(before, after)
    details = {}
    details['summary'] = [before[:summary], after[:summary]] if before[:summary] != after[:summary]
    if after.key?(:appointment_status) && before[:appointment_status] != after[:appointment_status]
      details['appointment_status'] = [before[:appointment_status], after[:appointment_status]]
    end
    if times_differ?(before[:start_at], after[:start_at])
      details['start_at'] = [before[:start_at]&.iso8601, after[:start_at]&.iso8601]
    end
    if times_differ?(before[:end_at], after[:end_at])
      details['end_at'] = [before[:end_at]&.iso8601, after[:end_at]&.iso8601]
    end
    details
  end

  def times_differ?(left, right)
    return false if left.blank? && right.blank?
    return true if left.blank? || right.blank?

    left.to_i != right.to_i
  end

  def activity_details_from(record)
    {
      'summary' => record.summary,
      'start_at' => record.start_at&.iso8601,
      'end_at' => record.end_at&.iso8601
    }
  end

  def parse_google_time(payload)
    return if payload.blank?

    value = payload['dateTime'].presence || payload['date']
    Time.iso8601(value)
  rescue ArgumentError
    Integrations::GoogleCalendar::Timezone.parse(value, zone: Integrations::GoogleCalendar::Timezone.for(account))
  end

  def serialize(event, record, calendar_id)
    start_at = event.dig('start', 'dateTime').presence || event.dig('start', 'date')
    end_at = event.dig('end', 'dateTime').presence || event.dig('end', 'date')
    {
      id: event['id'],
      verified: connection.is_active?,
      summary: event['summary'].presence || I18n.t('integration_apps.calendars.untitled'),
      start: start_at,
      end: end_at,
      all_day: event.dig('start', 'dateTime').blank?,
      html_link: event['htmlLink'],
      location: event['location'],
      status: event['status'],
      etag: event['etag'],
      description: event['description'],
      invitation_text: record&.invitation_text,
      meet_link: meet_link(event),
      connection_id: connection.id,
      calendar_id: calendar_id,
      deleted: record&.discarded? || false,
      deleted_note: self.class.deleted_note_for(record),
      created_by: user_payload(record&.created_by),
      creator: self.class.creator_payload(record),
      updated_by: user_payload(record&.updated_by),
      deleted_by: user_payload(record&.deleted_by),
      contact: contact_payload(record&.contact),
      conversation: conversation_payload(record&.conversation),
      bot_followup_policy: record&.bot_followup_policy.presence || {},
      appointment_status: record&.appointment_status.presence || 'none',
      invitation_status: record&.invitation_status,
      booking_source: record&.booking_source.presence || 'manual',
      origin: self.class.origin_payload(record),
      activities: self.class.serialize_activities(record)
    }
  end

  def meet_link(event)
    Array(event.dig('conferenceData', 'entryPoints')).find { |entry| entry['entryPointType'] == 'video' }&.fetch('uri', nil)
  end

  def user_payload(person)
    return if person.blank?

    { id: person.id, name: person.name }
  end

  def contact_payload(contact)
    return if contact.blank?

    { id: contact.id, name: contact.name, email: contact.email, phone_number: contact.phone_number }
  end

  def conversation_payload(conversation)
    return if conversation.blank?

    { id: conversation.display_id }
  end

  def notify_conversation!(conversation, action_type, record)
    return if conversation.blank?

    Integrations::GoogleCalendar::ActivityMessageService.new(
      conversation: conversation,
      action_type: action_type,
      user: user,
      event_data: { summary: record&.summary }
    ).perform
  end

  def notify_contact_or_bot!(params, conversation, record, google_event, event_name)
    reason = event_name == 'rescheduled' ? :reschedule : :confirmation
    return notify_explicit_whatsapp_template!(params, conversation, record, reason: reason) if params.key?(:send_whatsapp_template)

    if whatsapp_notice?(params, conversation, record, event_name)
      send_whatsapp_notice!(conversation, record, reason: reason)
    elsif send_to_contact?(params, conversation)
      send_to_contact!(conversation, record, google_event)
    end
  end

  def notify_explicit_whatsapp_template!(params, conversation, record, reason:)
    return unless params[:send_whatsapp_template] == true && actor_user && conversation.present?
    return unless record.appointment_status == 'pending_confirmation' || reason == :reschedule
    return record_notice_not_sent!(record, :notice_not_sent) unless customer_notice(conversation, record).whatsapp_cloud?

    send_whatsapp_notice!(conversation, record, reason: reason)
  end
  private :notify_explicit_whatsapp_template!

  # An appointment booked by a person from a WhatsApp Cloud conversation is confirmed to the customer once, when it is
  # created. What Captain books it confirms itself in the conversation.
  def whatsapp_notice?(params, conversation, record, event_name)
    event_name == 'created' && conversation.present? && send_to_contact?(params, conversation) &&
      record.booking_source != 'ai' && customer_notice(conversation, record).whatsapp_cloud?
  end

  def customer_notice(conversation, record, reason: :confirmation)
    Integrations::GoogleCalendar::CustomerNotice.new(
      conversation: conversation, record: record, timezone: account_timezone, sender: user,
      reason: reason
    )
  end

  # Unusable configured resources leave the appointment booked and explain where to fix the notice.
  def send_whatsapp_notice!(conversation, record, reason: :confirmation)
    return { status: 'queued' } if customer_notice(conversation, record, reason: reason).deliver!

    record_notice_not_sent!(record, :notice_not_sent)
  rescue StandardError => e
    Rails.logger.error("Calendar WhatsApp notice failed: #{e.class}")
    { status: 'not_sent', reason: 'delivery_failed' }
  end

  def record_notice_not_sent!(record, action_type)
    notify_conversation!(record.conversation, action_type, record)
    result = { status: 'not_sent', reason: 'template_unavailable', templates_path: "/app/accounts/#{account.id}/settings/templates" }
    record.activities.create!(account_id: account.id, user: user, action: 'updated', details: { 'customer_notice' => result })
    result
  end

  # Only a person cancelling an upcoming appointment of a conversation tells the customer. The customer (template button),
  # Captain and Google do not.
  def cancellation_notice?(record, conversation)
    user.is_a?(User) && record.start_at&.future? && conversation.present?
  end

  def send_cancellation_notice!(record, conversation)
    return unless cancellation_notice?(record, conversation)

    conversation.save! if conversation.new_record?

    notice = Integrations::GoogleCalendar::CustomerNotice.new(
      conversation: conversation, record: record, timezone: account_timezone, sender: user,
      reason: :cancellation
    )
    return unless notice.whatsapp_cloud?
    return if notice.deliver!

    record_notice_not_sent!(record, :cancellation_notice_not_sent)
  rescue StandardError => e
    Rails.logger.error("Calendar WhatsApp cancellation notice failed: #{e.class}")
  end

  def send_to_contact?(params, conversation)
    return conversation.present? && params[:send_whatsapp_template] == true if params.key?(:send_whatsapp_template)

    conversation.present? && ActiveModel::Type::Boolean.new.cast(params[:send_to_contact])
  end

  def send_to_contact!(conversation, record, google_event)
    zone = Time.find_zone!(account_timezone)
    start_label = record.start_at&.in_time_zone(zone)&.strftime('%Y-%m-%d %H:%M')
    meet = meet_link(google_event)
    content = I18n.t('integration_apps.calendars.customer_message', title: record.summary, start_at: start_label)
    content = "#{content}\n#{record.html_link}" if record.html_link.present?
    content = "#{content}\n#{meet}" if meet.present?
    conversation.messages.create!(
      account_id: conversation.account_id,
      inbox_id: conversation.inbox_id,
      message_type: :outgoing,
      content: content,
      sender: user
    )
  end
end
