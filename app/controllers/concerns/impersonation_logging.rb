module ImpersonationLogging
  def destroy
    token_entry = impersonation_token_entry
    return super unless token_entry

    super do |user|
      ImpersonationLogger.log('ended', user: user, super_admin_id: token_entry[:impersonated_by], ip: request.remote_ip)
      yield user if block_given?
    end
  end

  private

  def consume_impersonation_link
    !@impersonation || @resource.consume_sso_auth_token(params[:sso_auth_token])
  end

  # MFA verifies the agent first, then completes the same short-lived support session.
  def sign_in_mfa_user(user)
    return super if params[:sso_auth_token].blank?
    return render_create_error_bad_credentials unless @resource&.id == user.id
    return super unless @impersonation
    return render_create_error_bad_credentials unless consume_impersonation_link

    authenticate_resource_with_sso_token
    log_impersonation_started
    render_create_success
  end

  def impersonation_token_entry
    token_entry = (@resource&.tokens&.dig(@token&.client) || {}).with_indifferent_access
    token_entry if token_entry[:impersonation]
  end

  def log_impersonation_started
    ImpersonationLogger.log('started', user: @resource, super_admin_id: @impersonator_id, ip: request.remote_ip)
  end
end
