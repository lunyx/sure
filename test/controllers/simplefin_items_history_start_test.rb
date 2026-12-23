require "test_helper"

class SimplefinItemsHistoryStartTest < ActionDispatch::IntegrationTest
  setup do
    @family = families(:dylan_family)
    @item = SimplefinItem.create!(family: @family, name: "SF Conn", access_url: "https://example.com/access")
    simplefin_account = @item.simplefin_accounts.create!(
      name: "Checking", account_id: "acct_1", currency: "USD", account_type: "checking", current_balance: 1500
    )
    @account = Account.create_from_simplefin_account(simplefin_account, "Depository", "checking")
    simplefin_account.update!(account: @account)
  end

  test "an admin sees both choices with the saved one selected" do
    sign_in users(:family_admin)

    get history_start_simplefin_item_url(@item)

    assert_response :success
    assert_select "input[type=radio][name='simplefin_item[history_start]'][value=two_years_back][checked]"
    assert_select "input[type=radio][name='simplefin_item[history_start]'][value=first_transaction]:not([checked])"
    assert_select "input[type=checkbox][name=apply_to_existing]:not([checked])"
  end

  test "saving first_transaction alone leaves the existing accounts as they are" do
    sign_in users(:family_admin)

    patch update_history_start_simplefin_item_url(@item), params: { simplefin_item: { history_start: "first_transaction" } }

    assert_redirected_to accounts_path
    assert @item.reload.history_start_first_transaction?
    assert Account.find(@account.id).has_opening_anchor?
  end

  test "saving first_transaction with apply_to_existing removes the existing accounts' opening balance" do
    sign_in users(:family_admin)

    patch update_history_start_simplefin_item_url(@item),
      params: { simplefin_item: { history_start: "first_transaction" }, apply_to_existing: "1" }

    assert_redirected_to accounts_path
    assert @item.reload.history_start_first_transaction?
    assert_not Account.find(@account.id).has_opening_anchor?
  end

  test "an unknown choice is rejected and changes nothing" do
    sign_in users(:family_admin)

    patch update_history_start_simplefin_item_url(@item), params: { simplefin_item: { history_start: "forever" }, apply_to_existing: "1" }

    assert_response :unprocessable_entity
    assert @item.reload.history_start_two_years_back?
    assert Account.find(@account.id).has_opening_anchor?
  end

  test "a member who is not an admin can't change it" do
    sign_in users(:family_member)

    patch update_history_start_simplefin_item_url(@item),
      params: { simplefin_item: { history_start: "first_transaction" }, apply_to_existing: "1" }

    assert_redirected_to accounts_path
    assert @item.reload.history_start_two_years_back?
    assert Account.find(@account.id).has_opening_anchor?
  end

  test "a connection from another family is not found" do
    sign_in users(:family_admin)
    other = SimplefinItem.create!(family: families(:empty), name: "Other", access_url: "https://example.com/other")

    patch update_history_start_simplefin_item_url(other), params: { simplefin_item: { history_start: "first_transaction" } }

    assert_response :not_found
    assert other.reload.history_start_two_years_back?
  end
end
