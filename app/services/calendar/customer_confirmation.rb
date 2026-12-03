# WhatsApp replies and Google invitation acceptance use the same idempotent transition and activity history.
class Calendar::CustomerConfirmation
  def initialize(record)
    @record = record
  end

  def perform(source: 'customer')
    @record.with_lock do
      next false if @record.discarded? || @record.appointment_status == 'confirmed' || @record.start_at&.past?

      before = @record.appointment_status
      @record.update!(appointment_status: 'confirmed')
      @record.activities.create!(account_id: @record.account_id, user: nil, action: 'updated',
                                 details: { 'appointment_status' => [before, 'confirmed'], 'source' => source })
      true
    end
  end
end
