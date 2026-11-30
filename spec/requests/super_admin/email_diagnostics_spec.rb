require 'rails_helper'

RSpec.describe 'Super Admin email diagnostics', type: :request do
  let(:super_admin) { create(:super_admin) }
  let(:user) { create(:user, skip_confirmation: false) }
  let(:service) { instance_double(Email::SesSuppressionService) }

  before do
    allow(Email::SesSuppressionService).to receive(:configured?).and_return(true)
    allow(Email::SesSuppressionService).to receive(:new).and_return(service)
  end

  %w[check_email_suppression clear_email_suppression send_test_email].each do |action|
    it "requires Super Admin authentication for #{action}" do
      post "/super_admin/users/#{user.id}/#{action}"
      expect(response).to redirect_to(new_super_admin_session_path)
    end

    it "returns 404 without SES configuration for #{action}" do
      sign_in(super_admin, scope: :super_admin)
      allow(Email::SesSuppressionService).to receive(:configured?).and_return(false)
      expect(service).not_to receive(:lookup)

      post "/super_admin/users/#{user.id}/#{action}"

      expect(response).to have_http_status(:not_found)
    end
  end

  context 'with an authenticated Super Admin' do
    before { sign_in(super_admin, scope: :super_admin) }

    it 'hides SES actions without configuration and keeps confirmation resend available' do
      allow(Email::SesSuppressionService).to receive(:configured?).and_return(false)

      get super_admin_user_path(user)

      expect(response).to have_http_status(:ok)
      expect(response.body).to include('Resend confirmation email')
      expect(response.body).not_to include('Check email delivery', 'Send test email', 'Unblock email')
    end

    %i[not_suppressed bounce complaint unavailable].each do |status|
      it "reports #{status} from the provider" do
        allow(service).to receive(:lookup).with(user.email).and_return(status: status)

        post check_email_suppression_super_admin_user_path(user)

        expect(response).to redirect_to(super_admin_user_path(user, suppression: status))
        expect(flash.to_hash.values.join).not_to include('translation missing')
      end
    end

    it 'clears a bounce after checking the current provider state' do
      allow(service).to receive(:lookup).with(user.email).and_return(status: :bounce)
      expect(service).to receive(:clear!).with(user.email)

      post clear_email_suppression_super_admin_user_path(user)

      expect(response).to redirect_to(super_admin_user_path(user))
      expect(flash[:notice]).to include('Unblocked')
    end

    %i[not_suppressed complaint unavailable].each do |status|
      it "does not clear #{status}, even when the UI claims a bounce" do
        allow(service).to receive(:lookup).with(user.email).and_return(status: status)
        expect(service).not_to receive(:clear!)

        post clear_email_suppression_super_admin_user_path(user), params: { suppression: 'bounce' }

        expect(response).to redirect_to(super_admin_user_path(user, suppression: status))
      end
    end

    it 'reports deletion failures without reporting success' do
      allow(service).to receive(:lookup).with(user.email).and_return(status: :bounce)
      allow(service).to receive(:clear!).with(user.email).and_raise(StandardError, 'Access denied')

      post clear_email_suppression_super_admin_user_path(user)

      expect(response).to redirect_to(super_admin_user_path(user))
      expect(flash[:error]).to include("Couldn't unblock", 'Access denied')
    end

    %i[bounce complaint].each do |status|
      it "blocks both test emails and confirmation resends for #{status}" do
        allow(service).to receive(:lookup).with(user.email).and_return(status: status)
        expect(EmailDeliveryTestMailer).not_to receive(:delivery_test)
        expect do
          post send_test_email_super_admin_user_path(user)
          post resend_confirmation_super_admin_user_path(user)
        end.not_to have_enqueued_job(ActionMailer::MailDeliveryJob)

        expect(response).to redirect_to(super_admin_user_path(user, suppression: status))
      end
    end

    it 'queues a test email for an unsuppressed address' do
      allow(service).to receive(:lookup).with(user.email).and_return(status: :not_suppressed)

      expect do
        post send_test_email_super_admin_user_path(user)
      end.to have_enqueued_mail(EmailDeliveryTestMailer, :delivery_test).with(user.email, user.name)
      expect(response).to redirect_to(super_admin_user_path(user))
    end

    it 'requires confirmation to unblock and shows complaint actions as disabled' do
      get super_admin_user_path(user), params: { suppression: 'bounce' }
      expect(response.body).to include('id="unblock-email-dialog"', clear_email_suppression_super_admin_user_path(user), 'data-confirm')

      get super_admin_user_path(user), params: { suppression: 'complaint' }
      expect(response.body).not_to include('id="unblock-email-dialog"', clear_email_suppression_super_admin_user_path(user))
      expect(response.body).to include('Blocked after a spam complaint')
    end
  end
end
