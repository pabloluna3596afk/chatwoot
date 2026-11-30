require 'rails_helper'

RSpec.describe 'Super Admin support action CSRF protection', type: :request do
  let(:super_admin) { create(:super_admin) }
  let(:user) { create(:user) }

  around do |example|
    previous = ActionController::Base.allow_forgery_protection
    ActionController::Base.allow_forgery_protection = true
    example.run
  ensure
    ActionController::Base.allow_forgery_protection = previous
  end

  before { sign_in(super_admin, scope: :super_admin) }

  %w[impersonate impersonation_link check_email_suppression clear_email_suppression send_test_email].each do |action|
    it "rejects #{action} without a CSRF token" do
      post "/super_admin/users/#{user.id}/#{action}"

      expect(response).to have_http_status(:unprocessable_entity)
    end
  end

  ['/super_admin/user_diagnostics', '/super_admin/user_diagnostics/destroy_subscriptions'].each do |path|
    it "rejects #{path} without a CSRF token" do
      post path, params: { user_id: user.id, subscription_ids: [1] }

      expect(response).to have_http_status(:unprocessable_entity)
    end
  end
end
