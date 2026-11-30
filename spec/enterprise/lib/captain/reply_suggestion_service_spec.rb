require 'rails_helper'

RSpec.describe Captain::ReplySuggestionService do
  describe '#use_search_tool?' do
    subject(:use_search_tool?) { described_class.allocate.send(:use_search_tool?) }

    before do
      allow(ChatwootApp).to receive(:chatwoot_cloud?).and_return(false)
      allow(ChatwootApp).to receive(:enterprise?).and_return(true)
      allow(ChatwootHub).to receive(:pricing_plan).and_return('premium')
    end

    it { is_expected.to be(true) }
  end

  describe '#offer_search_tool?' do
    subject(:offered) { service.send(:offer_search_tool?) }

    let(:service) { described_class.allocate }
    let(:account) { create(:account) }
    let(:assistant) { create(:captain_assistant, account: account) }
    let(:has_faqs) { true }

    before do
      allow(service).to receive(:use_search_tool?).and_return(true)
      allow(service).to receive(:account).and_return(account)
      allow(service).to receive(:search_assistant).and_return(nil)
      create(:captain_assistant_response, account: account, assistant: assistant) if has_faqs
    end

    it { is_expected.to be true }

    context 'without approved FAQs' do
      let(:has_faqs) { false }

      it { is_expected.to be false }
    end

    it 'keeps the existing eligibility gate' do
      allow(service).to receive(:use_search_tool?).and_return(false)
      expect(account).not_to receive(:captain_assistant_responses)
      expect(offered).to be false
    end

    it 'checks the selected assistant rather than unrelated account FAQs' do
      other_assistant = create(:captain_assistant, account: account)
      allow(service).to receive(:search_assistant).and_return(other_assistant)
      expect(offered).to be false
    end
  end
end
