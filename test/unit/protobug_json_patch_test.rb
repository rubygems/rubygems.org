# frozen_string_literal: true

# TODO: Remove this file once upgraded to json 3 compatible protobug gem. https://github.com/segiddins/protobug/pull/334

require "test_helper"

class ProtobugJsonPatchTest < ActiveSupport::TestCase
  should "decode and encode sigstore bundle JSON under json 3" do
    bundle_json = Rails.root.join("test/gems/sigstore-1.0.0.gem.sigstore.json").read

    bundle = Sigstore::Bundle::V1::Bundle.decode_json(bundle_json, registry: Sigstore::REGISTRY)

    assert_equal Sigstore::BundleType::BUNDLE_0_3.media_type, bundle.media_type

    round_tripped = Sigstore::Bundle::V1::Bundle.decode_json(bundle.to_json, registry: Sigstore::REGISTRY)

    assert_equal bundle, round_tripped
  end

  should "raise Protobug::DecodeError on invalid or non-object JSON" do
    ["", "NaN", "Infinity", "123", "[]"].each do |invalid_json|
      assert_raises(Protobug::DecodeError) do
        Sigstore::Bundle::V1::Bundle.decode_json(invalid_json, registry: Sigstore::REGISTRY)
      end
    end
  end
end
