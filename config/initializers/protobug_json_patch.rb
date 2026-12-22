# frozen_string_literal: true

# TODO: Remove this file once upgraded to json 3 compatible protobug gem. https://github.com/segiddins/protobug/pull/334

require "json"
require "protobug"

module ProtobugJsonPatch
  def decode_json(json, registry:, ignore_unknown_fields: false)
    hash = begin
      JSON.parse(json)
    rescue JSON::ParserError => e
      raise Protobug::DecodeError, "JSON failed to parse: #{e.message}"
    end

    raise Protobug::DecodeError, "expected hash, got #{hash.inspect}" unless hash.is_a?(Hash)

    decode_json_hash(hash, registry:, ignore_unknown_fields:)
  end

  module InstanceMethods
    def to_json(print_unknown_fields: false)
      JSON.generate(as_json(print_unknown_fields:))
    rescue JSON::GeneratorError => e
      raise Protobug::EncodeError, "failed to generate JSON: #{e}"
    end
  end
end

Protobug::Message.prepend(ProtobugJsonPatch)
Protobug::Message::InstanceMethods.prepend(ProtobugJsonPatch::InstanceMethods)
