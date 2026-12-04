# frozen_string_literal: true

module Status::Visibility
  extend ActiveSupport::Concern

  included do
    enum :visibility,
         { public: 0, unlisted: 1, private: 2, unleakable: 3, direct: 4, limited: 5 },
         suffix: :visibility,
         validate: true

    scope :distributable_visibility, -> { where(visibility: %i(public unlisted)) }
    scope :list_eligible_visibility, -> { where(visibility: %i(public unlisted private unleakable)) }
    scope :counted_visibility, -> { where.not(visibility: %i(direct unleakable)) }
    scope :visible_unleakable_to, lambda { |account_id|
      unleakable_visibility.where(account_id: account_id)
        .or(unleakable_visibility.where(account_id: Follow.where(target_account_id: account_id).select(:account_id)))
        .or(unleakable_visibility.where(id: Mention.where(account_id: account_id).select(:status_id)))
    }
    scope :without_inaccessible_unleakable, lambda { |account_id|
      ordinary = where.not(visibility: :unleakable)
      account_id ? ordinary.or(visible_unleakable_to(account_id)) : ordinary
    }
    scope :not_direct_visibility, -> { where.not(visibility: :direct) }

    validates :visibility, exclusion: { in: %w(direct limited) }, if: :reblog?

    before_validation :set_visibility, unless: :visibility?
  end

  class_methods do
    def selectable_visibilities
      visibilities.keys - %w(direct limited)
    end
  end

  def hidden?
    !distributable?
  end

  def distributable?
    public_visibility? || unlisted_visibility?
  end

  alias sign? distributable?

  private

  def set_visibility
    self.visibility ||= reblog.visibility if reblog?
    self.visibility ||= visibility_from_account
  end

  def visibility_from_account
    account.locked? ? :private : :public
  end
end
