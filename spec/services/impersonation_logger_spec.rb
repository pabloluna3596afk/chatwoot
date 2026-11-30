require 'rails_helper'

RSpec.describe ImpersonationLogger do
  it 'logs the actor, target, accounts and IP without authentication credentials' do
    actor = create(:super_admin)
    user = create(:user)
    expect(Rails.logger).to receive(:info) do |message|
      expect(message).to include('[SUPER_ADMIN_IMPERSONATION] started', "super_admin_id=#{actor.id}",
                                 "user_id=#{user.id}", 'ip=127.0.0.1')
      expect(message).not_to include('sso_auth_token', 'access-token', actor.encrypted_password, user.encrypted_password)
    end

    described_class.log('started', user: user, super_admin_id: actor.id, ip: '127.0.0.1')
  end
end
