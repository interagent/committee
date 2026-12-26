# frozen_string_literal: true

module Committee
  module Drivers
    module OpenAPI3
      # Finds the path of a document for a request without checking every path.
      #
      # OpenAPIParser::PathItemFinder splits and matches all the paths it is given on each request.
      # The index only gives it the paths whose literal segments equal the request's.
      # The index is built once, so paths added to the document afterwards are not found.
      class PathIndex
        Paths = Struct.new(:path)
        private_constant :Paths

        # @param [Hash{String => OpenAPIParser::Schemas::PathItem}] path_items
        def initialize(path_items)
          @path_items = path_items
          @positions = path_items.each_key.with_index.to_h
          # Nested by segment. Symbol keys: `:template` is any segment with a parameter,
          # and `:paths` are the paths that end there.
          @tree = {}
          path_items.each_key do |path|
            node = path.split('/').reduce(@tree) { |parent, segment| parent[segment.include?('{') ? :template : segment] ||= {} }
            (node[:paths] ||= []) << path
          end
        end

        # @param [String] method
        # @param [String] request_path
        # @return [OpenAPIParser::PathItemFinder::Result, nil]
        def find(method, request_path)
          OpenAPIParser::PathItemFinder.new(Paths.new(@path_items.slice(*candidates(request_path)))).operation_object(method, request_path)
        end

        private

        # In document order, because the finder prefers the first of equal matches.
        def candidates(request_path)
          nodes = request_path.split('/').reduce([@tree]) do |parents, segment|
            parents.flat_map { |node| node.values_at(segment, :template).compact }
          end
          nodes.flat_map { |node| node[:paths] || [] }.sort_by { |path| @positions[path] }
        end
      end
    end
  end
end
