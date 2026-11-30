class PayphoneBillingMailer < ApplicationMailer
  rescue_from(*ExceptionList::SMTP_EXCEPTIONS) { |error| raise error }

  def notice
    @payment = params[:payment]
    @account = @payment.account
    @event = params[:event]
    @body_key = %w[grace_started downgraded_to_free].include?(@event) ? 'body_with_deadline' : 'body'
    @billing_url = "#{ENV.fetch('FRONTEND_URL')}/app/accounts/#{@account.id}/settings/billing"
    @period_end_date = @payment.period_end.in_time_zone(Payphone::BillingLifecycle::ZONE).to_date
    @grace_end_date = Payphone::BillingPolicy.grace_end(@payment).in_time_zone(Payphone::BillingLifecycle::ZONE).to_date
    @days_remaining = @period_end_date - Time.current.in_time_zone(Payphone::BillingLifecycle::ZONE).to_date
    recipients = @account.administrators.pluck(:email)
    mail(to: recipients, subject: I18n.t("payphone.billing_notice.#{@event}.subject", plan: @payment.plan.name))
  end
end
