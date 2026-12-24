# frozen_string_literal: true

require "test_helper"

class Api::V1::AttestationsControllerTest < ActionController::TestCase
  context "on GET to show" do
    should "return the attestation for a published version" do
      version = create(:version)
      attestation = create(:attestation, version:)

      get :show, params: { id: version.full_name }, format: "json"

      assert_response :success
      assert_equal [attestation.body], JSON.parse(response.body)
    end

    should "not find a staged version" do
      version = create(:version, indexed: false, status: "staged")

      get :show, params: { id: version.full_name }, format: "json"

      assert_response :not_found
    end
  end
end
