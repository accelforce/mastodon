# frozen_string_literal: true

require 'rails_helper'

RSpec.describe REST::StatusEditSerializer do
  subject do
    serialized_record_json(
      status_edit,
      described_class
    )
  end

  let(:status_edit) { Fabricate(:status_edit) }

  context 'with an edit by a different account' do
    let(:author) { Fabricate(:account, cat: true) }
    let(:status) { Fabricate(:status, account: author) }
    let(:status_edit) { Fabricate(:status_edit, status: status, account: Fabricate(:account), text: 'な 나') }

    it 'follows the current Cat setting of the original author' do
      options = { scope: nil, scope_name: :current_user }
      expect(serialized_record_json(status_edit, described_class, options: options)).to include('content' => '<p>にゃ 냐</p>')

      author.update!(cat: false)
      expect(serialized_record_json(status_edit, described_class, options: options)).to include('content' => '<p>な 나</p>')
    end
  end

  context 'when created_at is populated' do
    it 'parses as RFC 3339 datetime' do
      expect(subject)
        .to include(
          'created_at' => match_api_datetime_format
        )
    end
  end
end
