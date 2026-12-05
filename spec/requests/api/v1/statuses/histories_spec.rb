# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'API V1 Statuses Histories' do
  let(:user)  { Fabricate(:user) }
  let(:token) { Fabricate(:accessible_access_token, resource_owner_id: user.id, scopes: scopes) }
  let(:scopes)  { 'read:statuses' }
  let(:headers) { { 'Authorization' => "Bearer #{token.token}" } }

  it 'includes avatars from the original author domain in edited content, warnings and polls' do
    author = Fabricate(:remote_account)
    avatar = Fabricate(:account, username: 'avatar', domain: author.domain)
    status = Fabricate(:status, account: author)
    Fabricate(:status_edit, status: status, account: user.account, text: '<p>:@avatar:</p>',
                            spoiler_text: ':@avatar:', poll_options: [':@avatar:', 'Other'])

    get "/api/v1/statuses/#{status.id}/history", headers: headers

    expect(response).to have_http_status(200)
    expect(response.parsed_body.first).to include(
      content: include(':@avatar:'),
      spoiler_text: ':@avatar:',
      poll: { options: [{ title: ':@avatar:' }, { title: 'Other' }] },
      emojis: contain_exactly(include(shortcode: '@avatar', visible_in_picker: false, url: end_with(avatar.avatar_original_url)))
    )
  end

  context 'with an oauth token' do
    describe 'GET /api/v1/statuses/:status_id/history' do
      let(:status) { Fabricate(:status, account: user.account) }

      before do
        get "/api/v1/statuses/#{status.id}/history", headers: headers
      end

      it 'returns http success' do
        expect(response).to have_http_status(200)
        expect(response.content_type)
          .to start_with('application/json')
        expect(response.parsed_body.size).to_not be 0
      end
    end
  end
end
