class Payphone::ExpirePendingPaymentsJob < ApplicationJob
  queue_as :scheduled_jobs

  def perform
    PayphonePayment.where(status: 'pending').where('created_at <= ?', PayphonePayment::ORDER_TTL.ago).find_each do |payment|
      payment.with_lock { payment.transition_to!('expired') if payment.pending? }
    end
  end
end
