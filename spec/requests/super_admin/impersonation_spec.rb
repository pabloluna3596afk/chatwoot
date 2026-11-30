require 'rails_helper'

RSpec.describe 'Super Admin support impersonation', type: :request do
  let(:actor) { create(:super_admin) }
  let(:user) { create(:user) }

  after { Current.reset }

  it 'requires Super Admin authentication for both POST actions' do
    post impersonation_link_super_admin_user_path(user)
    expect(response).to redirect_to(new_super_admin_session_path)

    post impersonate_super_admin_user_path(user)
    expect(response).to redirect_to(new_super_admin_session_path)
  end

  it 'does not generate a link while rendering the user' do
    sign_in(actor, scope: :super_admin)
    expect(ImpersonationLogger).not_to receive(:log)
    expect(Redis::Alfred).not_to receive(:setex).with(a_string_starting_with('USER_SSO_AUTH_TOKEN'), anything, anything)

    get super_admin_user_path(user)

    expect(response).to have_http_status(:ok)
    expect(response.body).to include(impersonation_link_super_admin_user_path(user))
    expect(response.body).not_to include('sso_auth_token=')
  end

  it 'creates a copyable link with the authenticated actor and no token in the audit log' do
    sign_in(actor, scope: :super_admin)
    expect(ImpersonationLogger).to receive(:log).with('link_created', user: user, super_admin_id: actor.id,
                                                                      ip: anything, via: 'copy')

    post impersonation_link_super_admin_user_path(user)

    expect(response).to have_http_status(:ok)
    url = URI.parse(response.parsed_body.fetch('url'))
    token = Rack::Utils.parse_query(url.query).fetch('sso_auth_token')
    expect(user.sso_auth_token_impersonator_id(token)).to eq(actor.id)
    expect(user.sso_auth_token_impersonation?(token)).to be(true)
  end

  it 'opens a newly generated link with a 303 redirect' do
    sign_in(actor, scope: :super_admin)
    expect(ImpersonationLogger).to receive(:log).with('link_created', user: user, super_admin_id: actor.id,
                                                                      ip: anything, via: 'open')

    post impersonate_super_admin_user_path(user)

    expect(response).to have_http_status(:see_other)
    expect(response.location).to include('/app/login?', 'impersonation=true')
  end

  it 'consumes the link once, persists the actor and logs successful login and logout', :aggregate_failures do
    token = user.generate_sso_auth_token(impersonated_by: actor)
    expect(ImpersonationLogger).to receive(:log).with('started', user: user, super_admin_id: actor.id, ip: anything)

    post '/auth/sign_in', params: { email: user.email, sso_auth_token: token }, as: :json

    expect(response).to have_http_status(:ok)
    headers = response.headers.slice('access-token', 'client', 'uid')
    entry = user.reload.tokens.fetch(headers.fetch('client'))
    expect(entry).to include('impersonation' => true, 'impersonated_by' => actor.id)
    expect(entry.fetch('expiry')).to be_within(10).of(2.days.from_now.to_i)
    expect(user.user_sessions).to be_empty
    expect(user.sso_auth_token_impersonator_id(token)).to be_nil
    expect(user.valid_sso_auth_token?(token)).to be(false)

    expect(ImpersonationLogger).to receive(:log).with('ended', user: user, super_admin_id: actor.id, ip: anything)
    delete '/auth/sign_out', headers: headers, as: :json
    expect(response).to have_http_status(:ok)
    expect(user.reload.tokens).not_to have_key(headers.fetch('client'))

    post '/auth/sign_in', params: { email: user.email, sso_auth_token: token }, as: :json
    expect(response).to have_http_status(:unauthorized)
  end

  it 'rejects a link consumed by a concurrent request before creating a session' do
    token = user.generate_sso_auth_token(impersonated_by: actor)
    allow(User).to receive(:from_email).with(user.email).and_return(user)
    allow(user).to receive(:consume_sso_auth_token).with(token).and_return(false)
    expect(ImpersonationLogger).not_to receive(:log)

    post '/auth/sign_in', params: { email: user.email, sso_auth_token: token }, as: :json

    expect(response).to have_http_status(:unauthorized)
    expect(user.reload.tokens).to be_empty
  end

  it 'expires unused links after five minutes' do
    token = user.generate_sso_auth_token(impersonated_by: actor)
    key = format(Redis::RedisKeys::USER_SSO_AUTH_TOKEN, user_id: user.id, token: token)
    expect(Redis::Alfred.ttl(key)).to be_between(290, 300)
    user.invalidate_sso_auth_token(token)
    expect(user.sso_auth_token_impersonator_id(token)).to be_nil
  end

  context 'when the agent requires MFA' do
    let(:account) { create(:account, enforce_mfa: true) }
    let(:user) { create(:user, account: account) }

    before do
      skip('Encryption is not configured') unless Chatwoot.encryption_configured?
      user.enable_two_factor!
      user.update!(otp_required_for_login: true)
    end

    it 'waits for OTP verification, then keeps the support actor and token lifetime', :aggregate_failures do
      token = user.generate_sso_auth_token(impersonated_by: actor)
      post '/auth/sign_in', params: { email: user.email, sso_auth_token: token }, as: :json
      expect(response).to have_http_status(:partial_content)
      expect(user.reload.tokens).to be_empty
      expect(user.valid_sso_auth_token?(token)).to be(true)
      mfa_token = response.parsed_body.fetch('mfa_token')
      expect(ImpersonationLogger).to receive(:log).with('started', user: user, super_admin_id: actor.id, ip: anything)

      post '/auth/sign_in', params: { email: user.email, sso_auth_token: token, mfa_token: mfa_token, otp_code: user.current_otp }, as: :json

      expect(response).to have_http_status(:ok)
      entry = user.reload.tokens.fetch(response.headers.fetch('client'))
      expect(entry).to include('impersonation' => true, 'impersonated_by' => actor.id)
      expect(entry.fetch('expiry')).to be_within(10).of(2.days.from_now.to_i)
      expect(user.user_sessions).to be_empty
    end
  end
end
