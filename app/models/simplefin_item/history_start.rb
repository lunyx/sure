# frozen_string_literal: true

# Where the history of a connection's accounts begins.
#
# An account created from a SimpleFIN connection gets the opening balance
# every new account gets: the balance it was linked with, dated two years
# back. SimpleFIN returns only a few months of transactions, so every day
# before the first of them shows that balance held flat (for an investment
# account, the shares held when it was linked, priced at each day's close).
# That keeps the net worth chart smooth, and it stays the default.
#
# "first_transaction" drops that opening balance instead, so the account has
# none, as an account linked through Plaid never does: its history then
# starts the day before its first imported entry.
#
# The choice applies to accounts the connection creates from then on.
# Accounts it already has change only when asked (apply_history_start!), since
# nothing records whether an opening balance is the default or one typed in
# for an account made by hand and linked later. Even then, an opening balance
# someone changed since it was created means "this much, on this day" and
# stays, like the entered anchors Account#ensure_opening_anchor_precedes_entries
# leaves alone.
module SimplefinItem::HistoryStart
  extend ActiveSupport::Concern

  included do
    enum :history_start,
      { two_years_back: "two_years_back", first_transaction: "first_transaction" },
      default: :two_years_back, prefix: true, validate: true
  end

  # Brings the accounts already linked to this connection in line with
  # history_start, when the person changing it asks for that, and queues a
  # sync for each one changed, so its balances are recalculated. Returns the
  # accounts changed.
  def apply_history_start!
    changed = simplefin_accounts.includes(:account, account_provider: :account).filter_map do |simplefin_account|
      account = simplefin_account.current_account
      account if account && apply_history_start_to(account)
    end

    changed.each(&:sync_later)
    changed
  end

  # Applies history_start to one account linked to the connection. Writes
  # through the opening balance manager rather than
  # Account#set_opening_anchor_balance, which would queue a sync the caller
  # schedules itself. Returns whether anything changed.
  def apply_history_start_to(account)
    if history_start_first_transaction?
      # Every one, not just the first: relinking can leave an account with a
      # second default, merged in from the account the new record made.
      defaults = account.valuations.opening_anchor.includes(:entry).map(&:entry).select { |entry| untouched?(entry) }
      defaults.each(&:destroy!)
      defaults.any?
    else
      # A manager of its own: Account#opening_balance_manager memoizes the
      # anchor, and the account passed in may be handed back to the caller.
      manager = Account::OpeningBalanceManager.new(account)
      # Whatever took it away, an account without one gets the default back,
      # as any account would have had when it was created.
      return false if manager.has_opening_anchor?

      # Where account creation put it: two years before then, or the day
      # before the oldest entry if that is earlier. At creation there is no
      # history yet, so the balance then is all it has; by now the history
      # starts at a balance of its own, and an anchor holding today's would
      # contradict it. The earliest calculated balance continues it instead.
      date = [ account.created_at.to_date - 2.years, manager.oldest_entry_date&.prev_day ].compact.min
      opening = account.balances.where(currency: account.currency).order(:date).first&.balance || account.balance
      result = manager.set_opening_balance(balance: opening, date: date)
      raise result.error if result.error

      result.changes_made?
    end
  end

  private
    # Never saved since it was created. Nothing flags an edit (the valuation
    # form doesn't set user_modified), but any save moves updated_at.
    def untouched?(entry)
      (entry.updated_at - entry.created_at).abs < 1.second
    end
end
