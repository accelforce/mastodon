# frozen_string_literal: true

require 'rails_helper'

RSpec.describe ProcessHashtagsService do
  describe '#call' do
    let(:status) { Fabricate(:status, visibility: :public, text: 'With tags #one #two') }

    it 'applies the explicit tags and the default community tag' do
      expect { subject.call(status) }
        .to change(Tag, :count).by(3)
      expect(status.reload.tags.map(&:name))
        .to contain_exactly('one', 'two', 'nitiasa')
    end
  end
end
