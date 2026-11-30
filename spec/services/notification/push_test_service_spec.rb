require 'rails_helper'

RSpec.describe Notification::PushTestService do
  let(:user) { create(:user) }
  let(:subscription) do
    create(:notification_subscription, user: user, subscription_type: :browser_push,
                                       subscription_attributes: {
                                         'endpoint' => 'https://push.example.com/SECRET-ENDPOINT',
                                         'p256dh' => 'SECRET-PUBLIC-KEY', 'auth' => 'SECRET-AUTH'
                                       })
  end
  let(:service) { described_class.new(user: user, subscription_ids: [subscription.id]) }

  before do
    allow(VapidService).to receive_messages(public_key: 'public', private_key: 'private')
  end

  it 'redacts subscription credentials from provider errors' do
    allow(WebPush).to receive(:payload_send).and_raise(StandardError,
                                                       'Rejected https://push.example.com/SECRET-ENDPOINT SECRET-PUBLIC-KEY SECRET-AUTH')

    result = service.perform.first

    expect(result[:status]).to eq(:failure)
    expect(result[:device]).to eq('push.example.com')
    expect(result[:message]).to include('Rejected', '[REDACTED]')
    expect(result.to_json).not_to include('SECRET-ENDPOINT', 'SECRET-PUBLIC-KEY', 'SECRET-AUTH')
  end

  it 'does not expose a malformed endpoint in the device column' do
    subscription.update!(subscription_attributes: { 'endpoint' => 'SECRET INVALID ENDPOINT' })
    allow(WebPush).to receive(:payload_send).and_raise(StandardError, 'Invalid endpoint')

    result = service.perform.first

    expect(result[:device]).to eq('—')
    expect(result.to_json).not_to include('SECRET INVALID ENDPOINT')
  end

  it 'never sends to subscriptions owned by another user' do
    other_subscription = create(:notification_subscription)
    allow(WebPush).to receive(:payload_send)

    result = described_class.new(user: user, subscription_ids: [other_subscription.id]).perform

    expect(result).to be_empty
    expect(WebPush).not_to have_received(:payload_send)
  end
end
