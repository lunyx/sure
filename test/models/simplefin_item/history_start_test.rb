require "test_helper"

class SimplefinItem::HistoryStartTest < ActiveSupport::TestCase
  include EntriesTestHelper

  setup do
    @family = families(:dylan_family)
    @item = SimplefinItem.create!(family: @family, name: "SF Conn", access_url: "https://example.com/access")
  end

  test "defaults to two years back" do
    assert @item.history_start_two_years_back?
  end

  test "an account created from the connection opens two years back by default" do
    account = create_linked_account

    assert account.has_opening_anchor?
    assert_equal 2.years.ago.to_date, account.opening_anchor_date
    assert_equal 1500, account.opening_anchor_balance
  end

  test "an account created from a connection set to first_transaction has no opening balance" do
    @item.update!(history_start: :first_transaction)

    account = create_linked_account

    assert_not account.has_opening_anchor?
  end

  test "first_transaction starts the history the day before the first imported entry" do
    account = create_linked_account
    first_day = 20.days.ago.to_date
    create_transaction(account: account, date: first_day, amount: 40)
    create_transaction(account: account, date: 5.days.ago.to_date, amount: 25)

    @item.update!(history_start: :first_transaction)
    assert_equal [ account ], @item.apply_history_start!

    account = Account.find(account.id)
    Balance::Materializer.new(account, strategy: :reverse).materialize_balances
    assert_not account.has_opening_anchor?
    assert_equal first_day.prev_day, account.balances.minimum(:date)
  end

  test "applying queues a sync of each account it changes" do
    account = create_linked_account
    @item.update!(history_start: :first_transaction)

    assert_difference -> { Sync.where(syncable: account).count }, 1 do
      @item.apply_history_start!
    end
  end

  test "applying reaches an untouched opening balance typed into an account made by hand and linked later" do
    opened_on = 3.years.ago.to_date
    account = travel_to(1.week.ago) do
      Account.create_and_sync(
        { family: @family, name: "Manual checking", balance: 900, currency: "USD",
          accountable_type: "Depository", accountable_attributes: {} },
        skip_initial_sync: true,
        opening_balance_date: opened_on
      )
    end
    simplefin_account = create_simplefin_account
    simplefin_account.update!(account: account)
    @item.update!(history_start: :first_transaction)

    # Nothing tells it from the default, which is why existing accounts
    # change only when the person saving the choice asks for it.
    assert_equal [ account ], @item.apply_history_start!
    assert_not Account.find(account.id).has_opening_anchor?
  end

  test "a relinked account's default is still removed" do
    account = create_linked_account
    travel 1.day do
      replacement = create_simplefin_account
      replacement.update!(account: account)
    end
    @item.update!(history_start: :first_transaction)

    assert_equal [ account ], @item.apply_history_start!
    assert_not Account.find(account.id).has_opening_anchor?
  end

  test "every default is removed when relinking left two" do
    account = create_linked_account
    # Merged in by a relink, past the one-valuation-a-day check that would
    # stop it being created here.
    second = account.entries.new(
      date: 2.years.ago.to_date, name: "Opening account value", amount: 1500, currency: "USD",
      entryable: Valuation.new(kind: "opening_anchor")
    )
    second.save!(validate: false)
    @item.update!(history_start: :first_transaction)

    assert_equal [ account ], @item.apply_history_start!
    assert_equal 0, account.valuations.opening_anchor.count
  end

  test "an opening balance someone changed is kept" do
    account = create_linked_account
    travel 1.hour do
      Account::OpeningBalanceManager.new(account).set_opening_balance(balance: 900, date: 3.years.ago.to_date)
    end
    untouched = create_linked_account
    @item.update!(history_start: :first_transaction)

    assert_equal [ untouched ], @item.apply_history_start!

    account = Account.find(account.id)
    assert account.has_opening_anchor?
    assert_equal 900, account.opening_anchor_balance
  end

  test "switching back opens two years before the account was created at the balance its history starts with" do
    account = create_linked_account
    create_transaction(account: account, date: 20.days.ago.to_date, amount: 40)
    @item.update!(history_start: :first_transaction)
    @item.apply_history_start!
    account = Account.find(account.id)
    Balance::Materializer.new(account, strategy: :reverse).materialize_balances
    first_balance = account.balances.order(:date).first

    @item.update!(history_start: :two_years_back)
    assert_equal [ account ], @item.apply_history_start!

    account = Account.find(account.id)
    assert_equal account.created_at.to_date - 2.years, account.opening_anchor_date
    assert_equal first_balance.balance, account.opening_anchor_balance
  end

  test "switching back after years of history opens before the oldest entry, not at today's balance" do
    account = create_linked_account
    oldest = 3.years.ago.to_date
    create_transaction(account: account, date: oldest, amount: 200)
    create_transaction(account: account, date: 1.year.ago.to_date, amount: -700)
    @item.update!(history_start: :first_transaction)
    @item.apply_history_start!
    account = Account.find(account.id)
    Balance::Materializer.new(account, strategy: :reverse).materialize_balances
    first_balance = account.balances.order(:date).first
    assert_not_equal account.balance, first_balance.balance

    @item.update!(history_start: :two_years_back)
    @item.apply_history_start!

    account = Account.find(account.id)
    assert_equal oldest.prev_day, account.opening_anchor_date
    assert_equal first_balance.balance, account.opening_anchor_balance
  end

  test "switching back before any balance is calculated opens at the current balance" do
    account = create_linked_account
    @item.update!(history_start: :first_transaction)
    @item.apply_history_start!
    account = Account.find(account.id)
    account.update!(balance: 1700)

    @item.update!(history_start: :two_years_back)
    @item.apply_history_start!

    account = Account.find(account.id)
    assert_equal 1700, account.opening_anchor_balance
  end

  test "applying again changes nothing" do
    account = create_linked_account
    @item.update!(history_start: :first_transaction)
    @item.apply_history_start!

    assert_empty @item.apply_history_start!

    @item.update!(history_start: :two_years_back)
    @item.apply_history_start!
    assert_empty @item.apply_history_start!
    assert_equal 1, account.valuations.opening_anchor.count
  end

  test "rejects an unknown history start" do
    @item.history_start = "forever"

    assert_not @item.valid?
  end

  private
    def create_simplefin_account
      @item.simplefin_accounts.create!(
        name: "Checking",
        account_id: "acct_#{SecureRandom.hex(4)}",
        currency: "USD",
        account_type: "checking",
        current_balance: 1500
      )
    end

    def create_linked_account
      simplefin_account = create_simplefin_account
      account = Account.create_from_simplefin_account(simplefin_account, "Depository", "checking")
      simplefin_account.update!(account: account)
      account
    end
end
