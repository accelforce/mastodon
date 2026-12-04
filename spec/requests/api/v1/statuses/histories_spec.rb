# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'API V1 Statuses Histories' do
  let(:user)  { Fabricate(:user) }
  let(:token) { Fabricate(:accessible_access_token, resource_owner_id: user.id, scopes: scopes) }
  let(:scopes)  { 'read:statuses' }
  let(:headers) { { 'Authorization' => "Bearer #{token.token}" } }

  context 'with an oauth token' do
    describe 'GET /api/v1/statuses/:status_id/history' do
      subject(:fetch_history) do
        get "/api/v1/statuses/#{status.id}/history", headers: headers
      end

      let(:status) { Fabricate(:status, account: user.account) }

      it 'returns http success' do
        fetch_history

        expect(response).to have_http_status(200)
        expect(response.content_type)
          .to start_with('application/json')
        expect(response.parsed_body.size).to_not be 0
      end

      context 'when the first edit opts out and changes the content warning' do
        let(:scopes) { 'read:statuses write:statuses' }
        let(:status) { PostStatusService.new.call(user.account, text: 'Before', spoiler_text: 'First CW') }

        it 'preserves each snapshot and formats it independently', :aggregate_failures do
          id = status.id.to_s
          get '/api/v1/timelines/public', headers: headers, params: { local: true }
          expect(response.parsed_body.pluck(:id)).to include(id)

          put "/api/v1/statuses/#{id}", headers: headers, params: { status: 'After #notag', spoiler_text: 'Second CW' }
          expect(response).to have_http_status(200)

          fetch_history

          expect(response).to have_http_status(200)
          expect(response.parsed_body.pluck(:content).map { |html| Nokogiri::HTML.fragment(html).text }).to eq ['Before #nitiasa', 'After #notag']
          expect(response.parsed_body.pluck(:spoiler_text)).to eq ['First CW', 'Second CW']
          expect(status.edits.ordered.pluck(:text, :spoiler_text)).to eq [['Before', 'First CW'], ['After #notag', 'Second CW']]
          expect(status.reload.tags.pluck(:name)).to contain_exactly('notag')

          get '/api/v1/timelines/public', headers: headers, params: { local: true }
          expect(response.parsed_body.pluck(:id)).to_not include(id)
        end
      end
    end
  end
end
