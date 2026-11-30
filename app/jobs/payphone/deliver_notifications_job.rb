class Payphone::DeliverNotificationsJob < ApplicationJob
  queue_as :mailers

  def perform(payment)
    Payphone::NotificationDelivery.call(payment)
  end
end
