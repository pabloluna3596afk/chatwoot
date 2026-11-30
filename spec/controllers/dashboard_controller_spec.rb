require 'rails_helper'

describe '/app/login', type: :request do
  before do
    allow(ViteRuby.instance.manifest).to receive(:vite_client_src).and_return(nil)
    allow(ViteRuby.instance.manifest).to receive(:resolve_entries).and_return(scripts: [], imports: [], stylesheets: [])
  end

  context 'with help center configuration' do
    let(:configured_url) { 'https://help.example.com/hc/help-center/es_EC' }

    before do
      allow(GlobalConfig).to receive(:get_value).and_call_original
      allow(GlobalConfig).to receive(:get_value).with('HELP_CENTER_URL').and_return(configured_url)
    end

    it 'exposes the installation URL ahead of the environment fallback' do
      with_modified_env COPILOT_PRODUCT_GUIDE_URL: 'https://fallback.example.com' do
        get '/app/login'
        expect(response.body).to include('"HELP_CENTER_URL":"https://help.example.com/hc/help-center/es_EC"')
      end
    end

    context 'without an installation URL' do
      let(:configured_url) { '' }

      it 'exposes the environment fallback' do
        with_modified_env COPILOT_PRODUCT_GUIDE_URL: 'http://help.example.com/guide' do
          get '/app/login'
          expect(response.body).to include('"HELP_CENTER_URL":"http://help.example.com/guide"')
        end
      end

      [nil, '', 'javascript:alert(1)', 'ftp://help.example.com', '/guide', 'https://', 'https://invalid host'].each do |url|
        it "ignores an empty or invalid fallback #{url.inspect}" do
          with_modified_env COPILOT_PRODUCT_GUIDE_URL: url do
            get '/app/login'
            expect(response.body).to include('"HELP_CENTER_URL":null')
          end
        end
      end
    end

    context 'with an invalid installation URL' do
      let(:configured_url) { 'javascript:alert(1)' }

      it 'ignores the value without using the fallback' do
        with_modified_env COPILOT_PRODUCT_GUIDE_URL: 'https://fallback.example.com' do
          get '/app/login'
          expect(response.body).to include('"HELP_CENTER_URL":null')
        end
      end
    end
  end

  context 'without DEFAULT_LOCALE' do
    it 'renders the dashboard' do
      get '/app/login'
      expect(response).to have_http_status(:success)
    end
  end

  context 'with DEFAULT_LOCALE' do
    it 'renders the dashboard' do
      with_modified_env DEFAULT_LOCALE: 'pt_BR' do
        get '/app/login'
        expect(response).to have_http_status(:success)
        expect(response.body).to include "selectedLocale: 'pt_BR'"
      end
    end
  end

  context 'with non-HTML format' do
    it 'returns not acceptable for JSON with error message' do
      get '/app/login', headers: { 'Accept' => 'application/json' }
      expect(response).to have_http_status(:not_acceptable)
      expect(response.parsed_body).to eq({ 'error' => 'Please use API routes instead of dashboard routes for JSON requests' })
    end
  end

  # Routes are loaded once on app start
  # hence Rails.application.reload_routes! is used in this spec
  # ref : https://stackoverflow.com/a/63584877/939299
  context 'with CW_API_ONLY_SERVER true' do
    it 'returns 404' do
      with_modified_env CW_API_ONLY_SERVER: 'true' do
        Rails.application.reload_routes!
        get '/app/login'
        expect(response).to have_http_status(:not_found)
      end
      Rails.application.reload_routes!
    end
  end
end
