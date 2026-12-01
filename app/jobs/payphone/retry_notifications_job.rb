class Payphone::RetryNotificationsJob < ApplicationJob
  queue_as :scheduled_jobs

  def perform
    PayphonePayment.where('status_history @> ?::jsonb', [{ delivery_pending: true }].to_json).find_each do |payment|
      Payphone::DeliverNotificationsJob.perform_later(payment)
    end
  end
end
