# frozen_string_literal: true

require 'rails_helper'

RSpec.describe AvatarEmoji do
  describe '.from_texts' do
    let!(:local) { Fabricate(:account, username: 'alice') }
    let!(:remote) { Fabricate(:account, username: local.username, domain: 'a.b') }
    let!(:punctuated) { Fabricate(:account, username: 'ops.dev-test', domain: remote.domain) }
    let!(:idn) { Fabricate(:account, username: 'bob', domain: 'xn--gr-zia.org') }

    it 'resolves exact shortcodes once using only local account records' do
      allow(ResolveAccountService).to receive(:new).and_call_original
      texts = [":@#{local.username}::@#{remote.acct}: :@#{local.username}:",
               ":@#{local.username.upcase}@#{Rails.configuration.x.local_domain.upcase}: :@ops.dev-test@a.b: :@bob@grå.org: :@missing@unknown.example:"]

      expect(described_class.from_texts(texts, remote.domain)).to contain_exactly(
        have_attributes(shortcode: "@#{local.username}", account: remote),
        have_attributes(shortcode: "@#{remote.acct}", account: remote),
        have_attributes(shortcode: "@#{local.username.upcase}@#{Rails.configuration.x.local_domain.upcase}", account: local),
        have_attributes(shortcode: '@ops.dev-test@a.b', account: punctuated),
        have_attributes(shortcode: '@bob@grå.org', account: idn)
      )
      expect(ResolveAccountService).to_not have_received(:new)
      expect(CustomEmoji.count).to eq(0)
    end

    it 'scans visible text nodes in remote HTML without scanning attributes or joining nodes' do
      status = Fabricate.build(:status, account: remote, text: %(<p title=":@bob@grå.org:">:@#{local.username}: <span>:@bo</span>b@grå.org:</p><script>":@bob@grå.org:"</script>))

      expect(status.emojis).to contain_exactly(have_attributes(account: remote))
    end
  end

  describe '#image' do
    let(:account) { Fabricate.build(:account, avatar_file_name: 'avatar.gif', avatar_content_type: 'image/gif') }

    it 'exposes original and static avatar renditions' do
      image = described_class.new(account: account, shortcode: '@alice').image

      expect(image.url).to eq(account.avatar_original_url)
      expect(image.url(:static)).to eq(account.avatar_static_url)
      expect(image.url(:static)).to_not eq(image.url)
    end

    context 'with a static avatar' do
      let(:account) { Fabricate.build(:account, avatar_file_name: 'avatar.png', avatar_content_type: 'image/png') }

      it 'uses the original image for both renditions' do
        image = described_class.new(account: account, shortcode: '@alice').image
        expect(image.url(:static)).to eq(image.url)
      end
    end
  end
end
