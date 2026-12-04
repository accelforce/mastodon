# frozen_string_literal: true

require 'rails_helper'

RSpec.describe DefaultHashtag do
  describe '.tags' do
    it 'appends the community tag alongside other tags' do
      expect(described_class.tags(Fabricate.build(:status, text: 'Hello #other'))).to eq %w(other nitiasa)
    end
  end

  describe '.text' do
    it 'leaves the authored text intact and displays a default hashtag' do
      status = Fabricate.build(:status, text: 'Hello')
      expect(described_class.text(status)).to eq 'Hello #nitiasa'
      expect(status.text).to eq 'Hello'
    end

    ['#nitiasa', '#NITIASA', '＃nitiasa', '#ｎｉｔｉａｓａ', '#NOTAG', '#notag #nitiasa'].each do |tags|
      it "preserves #{tags}" do
        expect(described_class.text(Fabricate.build(:status, text: "Hello #{tags}"))).to eq "Hello #{tags}"
      end
    end

    it 'does not add a tag to replies, non-public posts or remote posts' do
      statuses = [
        Fabricate.build(:status, text: 'Hello', thread: Fabricate(:status)),
        Fabricate.build(:status, text: 'Hello', visibility: :unlisted),
        Fabricate.build(:status, text: 'Hello', visibility: :private),
        Fabricate.build(:status, text: 'Hello', visibility: :direct),
        Fabricate.build(:status, text: '<p>Hello</p>', account: Fabricate(:account, domain: 'remote.example')),
      ]

      expect(statuses.map { |status| described_class.text(status) }).to eq statuses.map(&:text)
    end
  end
end
