require 'rails_helper'

RSpec.describe Article do
  let!(:account) { create(:account) }
  let(:user) { create(:user, account_ids: [account.id], role: :agent) }
  let!(:portal_1) { create(:portal, account_id: account.id, config: { allowed_locales: %w[en es] }) }
  let!(:category_1) { create(:category, slug: 'category_1', locale: 'en', portal_id: portal_1.id) }

  context 'with validations' do
    it { is_expected.to validate_presence_of(:account_id) }
    it { is_expected.to validate_presence_of(:author_id) }
    it { is_expected.to validate_presence_of(:title) }

    it 'validates content presence only for published articles' do
      article = build(:article, portal_id: portal_1.id, author_id: user.id, category_id: category_1.id,
                                title: 'test', content: nil, status: :draft)
      expect(article).to be_valid

      article.status = :published
      expect(article).not_to be_valid
      expect(article.errors[:content]).to include("can't be blank")
    end

    it 'validates uniqueness and format when changing a slug' do
      existing = create(:article, portal: portal_1, author: user, slug: 'existing-slug')
      article = create(:article, portal: portal_1, author: user, slug: 'another-slug')

      article.slug = existing.slug
      expect(article).not_to be_valid

      article.slug = 'invalid slug'
      expect(article).not_to be_valid
    end

    it 'rejects reserved slugs that collide with help center routes' do
      Article::RESERVED_SLUGS.each do |reserved_slug|
        article = build(:article, portal_id: portal_1.id, author_id: user.id, category_id: category_1.id,
                                  title: reserved_slug, slug: reserved_slug, content: 'content')
        expect(article).not_to be_valid
        expect(article.errors[:slug]).to include('is reserved')
      end
    end
  end

  describe 'associations' do
    it { is_expected.to belong_to(:account) }
    it { is_expected.to belong_to(:author) }
  end

  describe '#generate_article_search_terms' do
    it 'uses the routed LLM inside an internal usage context and returns search terms' do
      article = build(:article, account: account, portal: portal_1, category: category_1, author: user)
      chat = double('chat') # rubocop:disable RSpec/VerifiedDoubles
      service = instance_double(Llm::BaseAiService, chat: chat)
      response = double('response', content: '{"search_terms":["billing help"]}') # rubocop:disable RSpec/VerifiedDoubles
      user_prompt = "title: #{article.title} \n description: #{article.description} \n content: #{article.content}"

      allow(Llm::Config).to receive(:api_key_configured?).and_return(true)
      expect(Llm::BaseAiService).to receive(:new).with(feature: 'article_search_terms', account: account).and_return(service)
      expect(chat).to receive(:with_instructions).with(article.article_to_search_terms_prompt).and_return(chat)
      expect(chat).to receive(:with_provider_options).with(response_format: { type: 'json_object' }).and_return(chat)
      expect(chat).to receive(:ask).with(user_prompt) do
        expect(Llm::UsageContext.current).to include(
          account_id: account.id, bucket: 'internal', feature: 'article_search_terms'
        )
        response
      end

      expect(article.generate_article_search_terms).to eq(['billing help'])
    end
  end

  # This validation happens in ApplicationRecord
  describe 'length validations' do
    let(:article) do
      create(:article, category_id: category_1.id, content: 'This is the content', description: 'this is the description',
                       slug: 'this-is-title', title: 'this is title',
                       portal_id: portal_1.id, author_id: user.id)
    end

    context 'when it validates content length' do
      it 'valid when within limit' do
        article.content = 'a' * 1000
        expect(article.valid?).to be true
      end

      it 'invalid when crossed the limit' do
        article.content = 'a' * 25_001
        article.valid?
        expect(article.errors[:content]).to include('is too long (maximum is 20000 characters)')
      end
    end
  end

  describe 'add_locale_to_article' do
    let(:portal) { create(:portal, config: { allowed_locales: %w[en es pt], default_locale: 'es' }) }
    let(:category) { create(:category, slug: 'category_1', locale: 'pt', portal_id: portal.id) }

    it 'adds locale to article from category' do
      article = create(:article, category_id: category.id, content: 'This is the content', description: 'this is the description',
                                 slug: 'this-is-title', title: 'this is title',
                                 portal_id: portal.id, author_id: user.id)
      expect(article.locale).to eq(category.locale)
    end

    it 'adds locale to article from portal' do
      article = create(:article, content: 'This is the content', description: 'this is the description',
                                 slug: 'this-is-title', title: 'this is title',
                                 portal_id: portal.id, author_id: user.id, locale: '')
      expect(article.locale).to eq(portal.default_locale)
    end
  end

  describe '#translation_family' do
    let(:article_root) { create(:article, portal: portal_1, author: user, locale: 'en') }

    it 'returns the root article and its translations from the same portal' do
      translation = create(:article, portal: portal_1, author: user, locale: 'es', associated_article_id: nil)
      translation.update!(associated_article_id: article_root.id)

      expect(translation.translation_family).to contain_exactly(article_root, translation)
    end
  end

  describe 'search' do
    let!(:portal_2) { create(:portal, account_id: account.id, config: { allowed_locales: %w[en es] }) }
    let!(:category_2) { create(:category, slug: 'category_2', locale: 'es', portal_id: portal_1.id) }
    let!(:category_3) { create(:category, slug: 'category_3', locale: 'es', portal_id: portal_2.id) }

    before do
      create(:article, category_id: category_1.id, content: 'This is the content', description: 'this is the description',
                       slug: 'this-is-title', title: 'this is title',
                       portal_id: portal_1.id, author_id: user.id)
      create(:article, category_id: category_1.id, slug: 'title-1', title: 'title 1', content: 'This is the content', portal_id: portal_1.id,
                       author_id: user.id)
      create(:article, category_id: category_2.id, slug: 'title-2', title: 'title 2', portal_id: portal_2.id, author_id: user.id)
      create(:article, category_id: category_2.id, slug: 'title-3', title: 'title 3', portal_id: portal_1.id, author_id: user.id)
      create(:article, category_id: category_3.id, slug: 'title-6', title: 'title 6', portal_id: portal_2.id, author_id: user.id, status: :published)
      create(:article, category_id: category_2.id, slug: 'title-7', title: 'title 7', portal_id: portal_1.id, author_id: user.id, status: :published)
    end

    context 'when no parameters passed' do
      it 'returns all the articles in portal' do
        records = portal_1.articles.search({})
        expect(records.count).to eq(portal_1.articles.count)

        records = portal_2.articles.search({})
        expect(records.count).to eq(portal_2.articles.count)
      end
    end

    context 'when params passed' do
      it 'returns all the articles with all the params filters' do
        params = { query: 'title', locale: 'es', category_slug: 'category_3' }
        records = portal_2.articles.search(params)
        expect(records.count).to eq(1)

        params = { query: 'this', locale: 'en', category_slug: 'category_1' }
        records = portal_1.articles.search(params)
        expect(records.count).to eq(2)

        params = { status: 'published' }
        records = portal_1.articles.search(params)
        expect(records.count).to eq(portal_1.articles.published.size)
      end
    end

    context 'when some params missing' do
      it 'returns data with category slug' do
        params = { category_slug: 'category_2' }
        records = portal_1.articles.search(params)
        expect(records.count).to eq(2)
      end

      it 'returns data with locale' do
        params = { locale: 'es' }
        records = portal_2.articles.search(params)
        expect(records.count).to eq(2)

        params = { locale: 'en' }
        records = portal_1.articles.search(params)
        expect(records.count).to eq(2)
      end

      it 'returns data with text_search query' do
        params = { query: 'title' }
        records = portal_2.articles.search(params)

        expect(records.count).to eq(2)

        params = { query: 'title' }
        records = portal_1.articles.search(params)

        expect(records.count).to eq(4)

        params = { query: 'the content' }
        records = portal_1.articles.search(params)

        expect(records.count).to eq(2)
      end

      it 'returns data with text_search query and locale' do
        params = { query: 'title', locale: 'es' }
        records = portal_2.articles.search(params)
        expect(records.count).to eq(2)
      end

      it 'returns records with locale and category_slug' do
        params = { category_slug: 'category_2', locale: 'es' }
        records = portal_1.articles.search(params)
        expect(records.count).to eq(2)
      end

      it 'return records with category_slug and text_search query' do
        params = { category_slug: 'category_2', query: 'title' }
        records = portal_1.articles.search(params)
        expect(records.count).to eq(2)
      end

      it 'returns records with author and category_slug' do
        params = { category_slug: 'category_2', author_id: user.id }
        records = portal_1.articles.search(params)
        expect(records.count).to eq(2)
      end

      it 'auto saves article slug' do
        article = create(:article, category_id: category_1.id, title: 'the awesome article 1', content: 'This is the content', portal_id: portal_1.id,
                                   author_id: user.id)
        expect(article.slug).to include('the-awesome-article-1')
        expect(article.slug).to match(/\A\d{10}-the-awesome-article-1-[a-f0-9]{8}\z/)
      end
    end
  end

  describe '#to_llm_text' do
    it 'returns formatted article text' do
      category = create(:category, name: 'Test Category', slug: 'test_category', portal_id: portal_1.id)
      article = create(:article, title: 'Test Article', category_id: category.id, content: 'This is the content', portal_id: portal_1.id,
                                 author_id: user.id)
      expected_output = <<~TEXT
        Title: #{article.title}
        ID: #{article.id}
        Status: #{article.status}
        Category: #{category.name}
        Author: #{user.name}
        Views: #{article.views}
        Created At: #{article.created_at}
        Updated At: #{article.updated_at}
        Content:
        #{article.content}
      TEXT

      expect(article.to_llm_text).to eq(expected_output)
    end
  end

  describe '.update_positions' do
    let!(:article_a) { create(:article, portal: portal_1, category: category_1, author: user, position: 10) }
    let!(:article_b) { create(:article, portal: portal_1, category: category_1, author: user, position: 11) }
    let!(:article_c) { create(:article, portal: portal_1, category: category_1, author: user, position: 30) }

    it 're-spaces the category to clean gaps and places a collided move after its tie' do
      # Dropping C into the tight 10/11 gap gives a floored midpoint of 10, colliding with A
      positions = described_class.update_positions(portal: portal_1, positions_hash: { article_c.id => 10 })

      expect(article_a.reload.position).to eq(10)
      expect(article_c.reload.position).to eq(20)
      expect(article_b.reload.position).to eq(30)
      expect(positions).to eq(article_a.id => 10, article_c.id => 20, article_b.id => 30)
    end

    it 'leaves a lone article untouched and returns nothing to sync' do
      lone = create(:article, portal: portal_1, category: create(:category, portal_id: portal_1.id), author: user, position: 20)

      positions = described_class.update_positions(portal: portal_1, positions_hash: { lone.id => 20 })

      expect(lone.reload.position).to eq(20)
      expect(positions).to be_empty
    end
  end

  describe 'published article webhooks' do
    let(:article) { create(:article, portal: portal_1, author: user, status: :draft) }

    before do
      allow(Rails.configuration.dispatcher).to receive(:dispatch)
    end

    [false, true].each do |enabled|
      context "with the feature #{enabled ? 'enabled' : 'disabled'}" do
        before do
          if enabled
            account.enable_features!('help_center_article_webhooks')
          else
            account.disable_features!('help_center_article_webhooks')
          end
          portal_1.reload
        end

        it 'gates publishing and excludes previous unpublished text' do
          article.update!(title: 'Private draft', content: 'Private body')
          article.update!(status: :published, title: 'Public title', content: 'Public body')

          if enabled
            expect(Rails.configuration.dispatcher).to have_received(:dispatch).with(
              'article.updated', kind_of(Time), article_data: hash_including(title: 'Public title', content: 'Public body'),
                                                changed_attributes: { 'status' => %w[draft published] }
            )
          else
            expect(Rails.configuration.dispatcher).not_to have_received(:dispatch).with('article.updated', any_args)
          end
        end

        it 'gates editing published articles' do
          article.update!(status: :published)
          article.update!(title: 'Public edit', draft_content: 'Private staged body')

          if enabled
            expect(Rails.configuration.dispatcher).to have_received(:dispatch).with(
              'article.updated', kind_of(Time), article_data: hash_including(title: 'Public edit'),
                                                changed_attributes: hash_including('title' => [article.title_before_last_save, 'Public edit'])
            )
          else
            expect(Rails.configuration.dispatcher).not_to have_received(:dispatch).with('article.updated', any_args)
          end
        end

        it 'does not emit draft or archived text' do
          article.update!(content: 'Private draft body')
          article.update!(status: :archived, content: 'Private archived body')
          article.destroy!

          expect(Rails.configuration.dispatcher).not_to have_received(:dispatch).with(/article[.]/, any_args)
        end

        it 'announces leaving published with only the id and status' do
          article.update!(status: :published)
          article.update!(status: :archived, content: 'Private archive')

          if enabled
            expect(Rails.configuration.dispatcher).to have_received(:dispatch).with(
              'article.updated', kind_of(Time),
              article_data: { id: article.id, account: account.webhook_data, portal: portal_1.webhook_data,
                              slug: article.slug, status: 'archived' },
              changed_attributes: { 'status' => %w[published archived] }
            )
          else
            expect(Rails.configuration.dispatcher).not_to have_received(:dispatch).with('article.updated', any_args)
          end
        end
      end
    end

    context 'with published webhooks enabled' do
      before { account.enable_features!('help_center_article_webhooks') }

      it 'snapshots published text for asynchronous delivery and omits staged drafts' do
        published = create(:article, portal: portal_1, author: user, title: 'Public title', content: 'Public body')
        published.update!(status: :archived, title: 'Private title', content: 'Private body')

        expect(Rails.configuration.dispatcher).to have_received(:dispatch).with(
          'article.created', kind_of(Time), article_data: hash_including(title: 'Public title', content: 'Public body', status: 'published')
        )
      end

      it 'does not emit staged draft edits or reordering' do
        article.update!(status: :published)
        expect(Rails.configuration.dispatcher).not_to receive(:dispatch).with('article.updated', any_args)

        article.update!(draft_title: 'Private title', draft_content: 'Private body', position: 20)
      end

      it 'emits deletion of a published article' do
        article.update!(status: :published)
        data = article.webhook_data
        article.destroy!

        expect(Rails.configuration.dispatcher).to have_received(:dispatch).with('article.deleted', kind_of(Time), article_data: data)
      end
    end
  end
end
