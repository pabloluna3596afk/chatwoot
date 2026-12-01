require 'rails_helper'

RSpec.describe Payphone::TokenizationAccess do
  let(:account) { create(:account) }
  let(:actor) { create(:user, account: account, role: :agent) }

  it 'does not grant card access through Enterprise custom role permissions' do
    role = create(:custom_role, account: account, permissions: CustomRole::PERMISSIONS)
    account.account_users.find_by!(user: actor).update!(custom_role: role)
    access = described_class.new(account: account, actor: actor)
    expect { access.payment_methods }.to raise_error(Pundit::NotAuthorizedError)
    expect { access.revoke!(id: 1) }.to raise_error(Pundit::NotAuthorizedError)
  end

  it 'does not grant cross-account access to a Super Admin without membership' do
    super_admin = create(:super_admin)
    access = described_class.new(account: account, actor: super_admin)
    expect { access.payment_methods }.to raise_error(Pundit::NotAuthorizedError)
    expect { access.revoke!(id: 1) }.to raise_error(Pundit::NotAuthorizedError)
  end
end
