# frozen_string_literal: true

require "test_helper"

describe Committee::SchemaValidator::OpenAPI3::ParameterDeserializer do
  before do
    @validator_option = Committee::SchemaValidator::Option.new({}, open_api_3_schema, :open_api_3)
  end

  describe 'deserialize_parameters option' do
    it 'is enabled by default for OpenAPI 3' do
      option = Committee::SchemaValidator::Option.new({}, open_api_3_schema, :open_api_3)
      assert_equal true, option.deserialize_parameters
    end

    it 'can be disabled' do
      option = Committee::SchemaValidator::Option.new({ deserialize_parameters: false }, open_api_3_schema, :open_api_3)
      assert_equal false, option.deserialize_parameters
    end
  end

  describe 'parameter deserialization' do
    it 'deserializes form style object with explode=true' do
      raw_params = { 'role' => 'admin', 'status' => 'active' }
      param = create_param('filter', 'query', 'form', true, 'object', { 'role' => 'string', 'status' => 'string' })
      deserializer = create_deserializer([param])
      result = deserializer.deserialize_query_params(raw_params)

      assert_equal({ 'filter' => { 'role' => 'admin', 'status' => 'active' } }, result)
      assert_equal 'admin', result[:filter][:role]
    end

    it 'deserializes form style object with explode=false' do
      raw_params = { 'filter' => 'role,admin,status,active' }
      param = create_param('filter', 'query', 'form', false, 'object', { 'role' => 'string', 'status' => 'string' })
      deserializer = create_deserializer([param])
      result = deserializer.deserialize_query_params(raw_params)

      assert_equal({ 'filter' => { 'role' => 'admin', 'status' => 'active' } }, result)
    end

    it 'deserializes form style array with explode=true' do
      raw_params = { 'ids' => ['1', '2', '3'] }
      param = create_param('ids', 'query', 'form', true, 'array', 'integer')
      deserializer = create_deserializer([param])
      result = deserializer.deserialize_query_params(raw_params)

      assert_equal({ 'ids' => ['1', '2', '3'] }, result)
    end

    it 'deserializes form style array with explode=false' do
      raw_params = { 'ids' => '1,2,3' }
      param = create_param('ids', 'query', 'form', false, 'array', 'integer')
      deserializer = create_deserializer([param])
      result = deserializer.deserialize_query_params(raw_params)

      assert_equal({ 'ids' => ['1', '2', '3'] }, result)
    end

    it 'only restores repeated values for exploded arrays' do
      params = [create_param('exploded', 'query', 'form', true, 'array', 'integer'), create_param('compact', 'query', 'form', false, 'array', 'integer'), create_param('spaced', 'query', 'spaceDelimited', false, 'array', 'integer'), create_param('scalar', 'query', 'form', true, 'string', nil)]
      raw_params = { 'exploded' => '2', 'compact' => '2,3', 'spaced' => '2 3', 'scalar' => '2' }.freeze
      query_values = { 'exploded' => ['1', '2'], 'compact' => ['1', '2,3'], 'spaced' => ['1', '2 3'], 'scalar' => ['1', '2'] }
      deserializer = create_deserializer(params)

      result = deserializer.deserialize_query_params(raw_params, query_values)

      assert_equal({ 'exploded' => ['1', '2'], 'compact' => ['2', '3'], 'spaced' => ['2', '3'], 'scalar' => '2' }, result)
      assert_equal '2', raw_params['exploded']
    end

    [['spaceDelimited', '2 3'], ['pipeDelimited', '2|3']].each do |style, value|
      [nil, false].each do |explode|
        it "uses the last #{style} query value with explode=#{explode.inspect}" do
          param = create_param('ids', 'query', style, explode, 'array', 'integer')
          raw_params = { 'ids' => value }.freeze

          result = create_deserializer([param]).deserialize_query_params(raw_params, { 'ids' => ['1', value] })

          assert_equal({ 'ids' => ['2', '3'] }, result)
          assert_equal value, raw_params['ids']
        end
      end
    end

    it 'deserializes deepObject style' do
      raw_params = { 'filter[role]' => 'admin', 'filter[status]' => 'active' }
      param = create_param('filter', 'query', 'deepObject', true, 'object', { 'role' => 'string', 'status' => 'string' })
      deserializer = create_deserializer([param])
      result = deserializer.deserialize_query_params(raw_params)

      assert_equal({ 'filter' => { 'role' => 'admin', 'status' => 'active' } }, result)
    end

    it 'deserializes spaceDelimited style' do
      raw_params = { 'ids' => '1 2 3' }
      param = create_param('ids', 'query', 'spaceDelimited', false, 'array', 'integer')
      deserializer = create_deserializer([param])
      result = deserializer.deserialize_query_params(raw_params)

      assert_equal({ 'ids' => ['1', '2', '3'] }, result)
    end

    it 'deserializes pipeDelimited style' do
      raw_params = { 'ids' => '1|2|3' }
      param = create_param('ids', 'query', 'pipeDelimited', false, 'array', 'integer')
      deserializer = create_deserializer([param])
      result = deserializer.deserialize_query_params(raw_params)

      assert_equal({ 'ids' => ['1', '2', '3'] }, result)
    end

    it 'deserializes simple style array with explode=false for path params' do
      raw_params = { 'ids' => '1,2,3' }
      param = create_param('ids', 'path', 'simple', false, 'array', 'integer')
      deserializer = create_deserializer([param])
      result = deserializer.deserialize_path_params(raw_params)

      assert_equal({ 'ids' => ['1', '2', '3'] }, result)
    end

    it 'deserializes simple style array with explode=true for path params' do
      raw_params = { 'ids' => ['1', '2', '3'] }
      param = create_param('ids', 'path', 'simple', true, 'array', 'integer')
      deserializer = create_deserializer([param])
      result = deserializer.deserialize_path_params(raw_params)

      assert_equal({ 'ids' => ['1', '2', '3'] }, result)
    end

    it 'deserializes simple style object with explode=false for path params' do
      raw_params = { 'filter' => 'role,admin,status,active' }
      param = create_param('filter', 'path', 'simple', false, 'object', { 'role' => 'string', 'status' => 'string' })
      deserializer = create_deserializer([param])
      result = deserializer.deserialize_path_params(raw_params)

      assert_equal({ 'filter' => { 'role' => 'admin', 'status' => 'active' } }, result)
    end

    it 'deserializes simple style object with explode=true for path params' do
      raw_params = { 'filter' => 'role=admin,status=active' }
      param = create_param('filter', 'path', 'simple', true, 'object', { 'role' => 'string', 'status' => 'string' })
      deserializer = create_deserializer([param])
      result = deserializer.deserialize_path_params(raw_params)

      assert_equal({ 'filter' => { 'role' => 'admin', 'status' => 'active' } }, result)
    end

    it 'deserializes label style array with explode=false' do
      raw_params = { 'ids' => '.1,2,3' }
      param = create_param('ids', 'path', 'label', false, 'array', 'integer')
      deserializer = create_deserializer([param])
      result = deserializer.deserialize_path_params(raw_params)

      assert_equal({ 'ids' => ['1', '2', '3'] }, result)
    end

    it 'deserializes label style array with explode=true' do
      raw_params = { 'ids' => '.1.2.3' }
      param = create_param('ids', 'path', 'label', true, 'array', 'integer')
      deserializer = create_deserializer([param])
      result = deserializer.deserialize_path_params(raw_params)

      assert_equal({ 'ids' => ['1', '2', '3'] }, result)
    end

    it 'deserializes label style object with explode=false' do
      raw_params = { 'filter' => '.role,admin,status,active' }
      param = create_param('filter', 'path', 'label', false, 'object', { 'role' => 'string', 'status' => 'string' })
      deserializer = create_deserializer([param])
      result = deserializer.deserialize_path_params(raw_params)

      assert_equal({ 'filter' => { 'role' => 'admin', 'status' => 'active' } }, result)
    end

    it 'deserializes label style object with explode=true' do
      raw_params = { 'filter' => '.role=admin.status=active' }
      param = create_param('filter', 'path', 'label', true, 'object', { 'role' => 'string', 'status' => 'string' })
      deserializer = create_deserializer([param])
      result = deserializer.deserialize_path_params(raw_params)

      assert_equal({ 'filter' => { 'role' => 'admin', 'status' => 'active' } }, result)
    end

    it 'deserializes matrix style array with explode=false' do
      raw_params = { 'ids' => ';ids=1,2,3' }
      param = create_param('ids', 'path', 'matrix', false, 'array', 'integer')
      deserializer = create_deserializer([param])
      result = deserializer.deserialize_path_params(raw_params)

      assert_equal({ 'ids' => ['1', '2', '3'] }, result)
    end

    it 'deserializes matrix style array with explode=true' do
      raw_params = { 'ids' => ['1', '2', '3'] }
      param = create_param('ids', 'path', 'matrix', true, 'array', 'integer')
      deserializer = create_deserializer([param])
      result = deserializer.deserialize_path_params(raw_params)

      assert_equal({ 'ids' => ['1', '2', '3'] }, result)
    end

    it 'deserializes repeated matrix path segments into an array' do
      raw_params = { 'ids' => ';ids=1;ids=2' }
      param = create_param('ids', 'path', 'matrix', true, 'array', 'integer')
      deserializer = create_deserializer([param])

      assert_equal({ 'ids' => ['1', '2'] }, deserializer.deserialize_path_params(raw_params))
    end

    it 'deserializes an empty matrix array' do
      param = create_param('ids', 'path', 'matrix', true, 'array', 'integer')
      deserializer = create_deserializer([param])

      assert_equal({ 'ids' => [] }, deserializer.deserialize_path_params('ids' => ';ids'))
    end

    it 'rejects other names inside an exploded matrix array' do
      param = create_param('ids', 'path', 'matrix', true, 'array', 'string')
      deserializer = create_deserializer([param])

      assert_raises(Committee::ParameterDeserializationError) do
        deserializer.deserialize_path_params('ids' => ';ids=1;other=2')
      end
    end

    it 'deserializes matrix style object with explode=false' do
      raw_params = { 'filter' => ';filter=role,admin,status,active' }
      param = create_param('filter', 'path', 'matrix', false, 'object', { 'role' => 'string', 'status' => 'string' })
      deserializer = create_deserializer([param])
      result = deserializer.deserialize_path_params(raw_params)

      assert_equal({ 'filter' => { 'role' => 'admin', 'status' => 'active' } }, result)
    end

    it 'deserializes matrix style object with explode=true' do
      raw_params = { 'filter' => ';role=admin;status=active' }
      param = create_param('filter', 'path', 'matrix', true, 'object', { 'role' => 'string', 'status' => 'string' })
      deserializer = create_deserializer([param])
      result = deserializer.deserialize_path_params(raw_params)

      assert_equal({ 'filter' => { 'role' => 'admin', 'status' => 'active' } }, result)
    end

    it 'deserializes matrix style primitive' do
      raw_params = { 'id' => ';id=5' }
      param = create_param('id', 'path', 'matrix', false, 'string', nil)
      deserializer = create_deserializer([param])
      result = deserializer.deserialize_path_params(raw_params)

      assert_equal({ 'id' => '5' }, result)
    end

    it 'deserializes headers with simple style' do
      raw_params = { 'X-Filter' => 'role,admin,status,active' }
      param = create_param('X-Filter', 'header', 'simple', false, 'object', { 'role' => 'string', 'status' => 'string' })
      deserializer = create_deserializer([param])
      result = deserializer.deserialize_headers(raw_params)

      assert_equal({ 'X-Filter' => { 'role' => 'admin', 'status' => 'active' } }, result)
    end

    it 'matches header names without regard to case' do
      raw_headers = { 'x-filter' => 'role,admin,status,active', 'X-Other' => 'untouched' }
      param = create_param('X-Filter', 'header', 'simple', false, 'object', { 'role' => 'string', 'status' => 'string' })
      deserializer = create_deserializer([param])

      result = deserializer.deserialize_headers(raw_headers)

      assert_equal({ 'X-Filter' => { 'role' => 'admin', 'status' => 'active' }, 'X-Other' => 'untouched' }, result)
      assert_equal 'role,admin,status,active', raw_headers['x-filter']
    end

    it 'handles empty params gracefully' do
      raw_params = {}
      param = create_param('filter', 'query', 'form', true, 'object', { 'role' => 'string' })
      deserializer = create_deserializer([param])
      result = deserializer.deserialize_query_params(raw_params)

      assert_equal({}, result)
    end

    it 'handles nil param value' do
      raw_params = { 'filter' => nil }
      param = create_param('filter', 'query', 'form', false, 'object', { 'role' => 'string' })
      deserializer = create_deserializer([param])
      result = deserializer.deserialize_query_params(raw_params)

      assert_equal({ 'filter' => nil }, result)
    end

    it 'preserves unknown parameters' do
      raw_params = { 'role' => 'admin', 'unknown' => 'value' }
      param = create_param('filter', 'query', 'form', true, 'object', { 'role' => 'string' })
      deserializer = create_deserializer([param])
      result = deserializer.deserialize_query_params(raw_params)

      assert_equal 'admin', result[:filter][:role]
      assert_equal 'value', result[:unknown]
    end

    it 'handles empty object with form style explode=true' do
      raw_params = {}
      param = create_param('filter', 'query', 'form', true, 'object', { 'role' => 'string', 'status' => 'string' })
      deserializer = create_deserializer([param])
      result = deserializer.deserialize_query_params(raw_params)

      assert_equal({}, result)
    end

    it 'returns indifferent hashes' do
      raw_params = { 'role' => 'admin' }
      param = create_param('filter', 'query', 'form', true, 'object', { 'role' => 'string' })
      deserializer = create_deserializer([param])
      result = deserializer.deserialize_query_params(raw_params)

      assert_equal({ 'role' => 'admin' }, result['filter'])
      assert_equal 'admin', result['filter']['role']
      assert_equal({ 'role' => 'admin' }, result[:filter])
      assert_equal 'admin', result[:filter][:role]
    end

    it 'handles primitive values with form style' do
      raw_params = { 'id' => '123' }
      param = create_param('id', 'query', 'form', false, 'string', nil)
      deserializer = create_deserializer([param])
      result = deserializer.deserialize_query_params(raw_params)

      assert_equal({ 'id' => '123' }, result)
    end

    it 'handles primitive values with simple style' do
      raw_params = { 'id' => '123' }
      param = create_param('id', 'path', 'simple', false, 'string', nil)
      deserializer = create_deserializer([param])
      result = deserializer.deserialize_path_params(raw_params)

      assert_equal({ 'id' => '123' }, result)
    end

    it 'handles unsupported style gracefully' do
      raw_params = { 'id' => '123' }
      param = Struct.new(:name, :in, :style, :explode, :schema, :required).new('id', 'query', 'unsupported', false, create_schema('string', nil), false)
      deserializer = create_deserializer([param])
      result = deserializer.deserialize_query_params(raw_params)

      assert_equal({ 'id' => '123' }, result)
    end

    it 'handles form array when value is already array' do
      raw_params = { 'ids' => ['1', '2', '3'] }
      param = create_param('ids', 'query', 'form', false, 'array', 'integer')
      deserializer = create_deserializer([param])
      result = deserializer.deserialize_query_params(raw_params)

      assert_equal({ 'ids' => ['1', '2', '3'] }, result)
    end

    it 'deserializes label style primitive value' do
      raw_params = { 'id' => '.123' }
      param = create_param('id', 'path', 'label', false, 'string', nil)
      deserializer = create_deserializer([param])
      result = deserializer.deserialize_path_params(raw_params)

      assert_equal({ 'id' => '123' }, result)
    end

    it 'handles label style without leading dot' do
      raw_params = { 'id' => '123' }
      param = create_param('id', 'path', 'label', false, 'string', nil)
      deserializer = create_deserializer([param])
      result = deserializer.deserialize_path_params(raw_params)

      assert_equal({ 'id' => '123' }, result)
    end

    it 'rejects a matrix array with a missing prefix' do
      raw_params = { 'ids' => 'invalid' }
      param = create_param('ids', 'path', 'matrix', false, 'array', 'integer')
      deserializer = create_deserializer([param])

      error = assert_raises(Committee::ParameterDeserializationError) do
        deserializer.deserialize_path_params(raw_params)
      end
      assert_equal 'ids', error.parameter_name
      assert_equal 'invalid', error.raw_value
    end

    it 'rejects a matrix object with a missing prefix' do
      raw_params = { 'filter' => 'invalid' }
      param = create_param('filter', 'path', 'matrix', false, 'object', { 'role' => 'string' })
      deserializer = create_deserializer([param])

      error = assert_raises(Committee::ParameterDeserializationError) do
        deserializer.deserialize_path_params(raw_params)
      end
      assert_equal 'filter', error.parameter_name
      assert_equal 'invalid', error.raw_value
    end

    it 'handles matrix style primitive without prefix' do
      raw_params = { 'id' => 'invalid' }
      param = create_param('id', 'path', 'matrix', false, 'string', nil)
      deserializer = create_deserializer([param])
      result = deserializer.deserialize_path_params(raw_params)

      assert_equal({ 'id' => 'invalid' }, result)
    end

    it 'handles space delimited when value is already array' do
      raw_params = { 'ids' => ['1', '2', '3'] }
      param = create_param('ids', 'query', 'spaceDelimited', false, 'array', 'integer')
      deserializer = create_deserializer([param])
      result = deserializer.deserialize_query_params(raw_params)

      assert_equal({ 'ids' => ['1', '2', '3'] }, result)
    end

    it 'handles pipe delimited when value is already array' do
      raw_params = { 'ids' => ['1', '2', '3'] }
      param = create_param('ids', 'query', 'pipeDelimited', false, 'array', 'integer')
      deserializer = create_deserializer([param])
      result = deserializer.deserialize_query_params(raw_params)

      assert_equal({ 'ids' => ['1', '2', '3'] }, result)
    end

    it 'handles simple array when value is already array' do
      raw_params = { 'ids' => ['1', '2', '3'] }
      param = create_param('ids', 'path', 'simple', false, 'array', 'integer')
      deserializer = create_deserializer([param])
      result = deserializer.deserialize_path_params(raw_params)

      assert_equal({ 'ids' => ['1', '2', '3'] }, result)
    end

    it 'handles comma-separated object with odd number of elements' do
      raw_params = { 'filter' => 'role,admin,status' }
      param = create_param('filter', 'query', 'form', false, 'object', { 'role' => 'string', 'status' => 'string' })
      deserializer = create_deserializer([param])
      result = deserializer.deserialize_query_params(raw_params)

      assert_equal({ 'filter' => { 'role' => 'admin' } }, result)
    end

    it 'handles matrix object exploded with malformed pairs' do
      raw_params = { 'filter' => ';role=admin;invalid;status=active' }
      param = create_param('filter', 'path', 'matrix', true, 'object', { 'role' => 'string', 'status' => 'string' })
      deserializer = create_deserializer([param])
      result = deserializer.deserialize_path_params(raw_params)

      assert_equal({ 'filter' => { 'role' => 'admin', 'status' => 'active' } }, result)
    end

    it 'handles parameter without schema in simple style' do
      raw_params = { 'id' => '123' }
      param = Struct.new(:name, :in, :style, :explode, :schema, :required).new('id', 'path', 'simple', false, nil, false)
      deserializer = create_deserializer([param])
      result = deserializer.deserialize_path_params(raw_params)

      assert_equal({ 'id' => '123' }, result)
    end

    it 'handles parameter without schema in label style' do
      raw_params = { 'id' => '.123' }
      param = Struct.new(:name, :in, :style, :explode, :schema, :required).new('id', 'path', 'label', false, nil, false)
      deserializer = create_deserializer([param])
      result = deserializer.deserialize_path_params(raw_params)

      assert_equal({ 'id' => '123' }, result)
    end

    it 'handles parameter without schema in matrix style' do
      raw_params = { 'id' => ';id=123' }
      param = Struct.new(:name, :in, :style, :explode, :schema, :required).new('id', 'path', 'matrix', false, nil, false)
      deserializer = create_deserializer([param])
      result = deserializer.deserialize_path_params(raw_params)

      assert_equal({ 'id' => ';id=123' }, result)
    end

    it 'handles parameter without schema in form style' do
      raw_params = { 'id' => '123' }
      param = Struct.new(:name, :in, :style, :explode, :schema, :required).new('id', 'query', 'form', false, nil, false)
      deserializer = create_deserializer([param])
      result = deserializer.deserialize_query_params(raw_params)

      assert_equal({ 'id' => '123' }, result)
    end

    it 'handles form explode with symbol property keys' do
      raw_params = { 'role' => 'admin', 'status' => 'active' }
      # Create schema with symbol keys for properties
      schema = Struct.new(:type, :properties, :items).new('object', { role: Struct.new(:type).new('string'), status: Struct.new(:type).new('string') }, nil)
      param = Struct.new(:name, :in, :style, :explode, :schema, :required).new('filter', 'query', 'form', true, schema, false)
      deserializer = create_deserializer([param])
      result = deserializer.deserialize_query_params(raw_params)

      assert_equal({ 'filter' => { role: 'admin', status: 'active' } }, result)
    end
  end

  describe 'form style object with patternProperties' do
    it 'assigns keys matching a pattern to the exploded object' do
      param = pattern_param('filters', { 'role' => 'string' }, ['^score_'])
      result = create_deserializer([param]).deserialize_query_params({ 'role' => 'admin', 'score_gteq' => '50', 'other' => 'x' })

      assert_equal({ 'filters' => { 'role' => 'admin', 'score_gteq' => '50' }, 'other' => 'x' }, result)
    end

    it 'collects pattern keys when no declared property is present' do
      param = pattern_param('filters', {}, ['^score_'])
      result = create_deserializer([param]).deserialize_query_params({ 'score_gteq' => '50' })

      assert_equal({ 'filters' => { 'score_gteq' => '50' } }, result)
    end

    it 'keeps keys declared by other parameters or properties' do
      params = [pattern_param('filters', {}, ['^score']), create_param('score', 'query', 'form', true, 'integer', nil), create_param('ranges', 'query', 'form', true, 'object', { 'score_max' => 'integer' }),]
      result = create_deserializer(params).deserialize_query_params({ 'score' => '1', 'score_max' => '2', 'score_gteq' => '3' })

      assert_equal({ 'score' => '1', 'ranges' => { 'score_max' => '2' }, 'filters' => { 'score_gteq' => '3' } }, result)
    end

    it 'leaves a key unassigned when patterns of two parameters match it' do
      params = [pattern_param('filters', {}, ['^score_']), pattern_param('sorts', {}, ['_gteq$'])]
      result = create_deserializer(params).deserialize_query_params({ 'score_gteq' => '50' })

      assert_equal({ 'score_gteq' => '50' }, result)
    end

    it 'does not assign keys to a non-exploded object' do
      param = pattern_param('filters', {}, ['^score_'])
      param.explode = false
      result = create_deserializer([param]).deserialize_query_params({ 'score_gteq' => '50' })

      assert_equal({ 'score_gteq' => '50' }, result)
    end

    it 'assigns keys to a query object that leaves style and explode to their defaults' do
      param = pattern_param('filters', {}, ['^score_'], style: nil, explode: nil)
      result = create_deserializer([param]).deserialize_query_params({ 'score_gteq' => '50' })

      assert_equal({ 'filters' => { 'score_gteq' => '50' } }, result)
    end

    it 'does not move headers into a header object whose patterns match them' do
      param = pattern_param('X-Meta', {}, ['^X-'], location: 'header', style: nil, explode: nil)
      result = create_deserializer([param]).deserialize_headers({ 'X-Meta' => 'source,web', 'X-Request-Id' => 'abc', 'Accept' => 'json' })

      assert_equal({ 'X-Meta' => { 'source' => 'web' }, 'X-Request-Id' => 'abc', 'Accept' => 'json' }, result)
    end
  end

  describe 'header object parameters' do
    it 'keeps headers named like the properties of a header object' do
      param = create_param('X-Meta', 'header', nil, nil, 'object', { 'X-Request-Id' => 'string' })
      result = create_deserializer([param]).deserialize_headers({ 'X-Meta' => 'X-Request-Id,1', 'X-Request-Id' => 'abc' })

      assert_equal({ 'X-Meta' => { 'X-Request-Id' => '1' }, 'X-Request-Id' => 'abc' }, result)
    end
  end

  describe 'path item parameters' do
    [
      ['query', 'form', :deserialize_query_params],
      ['header', 'simple', :deserialize_headers],
      ['path', 'simple', :deserialize_path_params],
    ].each do |location, style, method|
      it "prefers the operation definition for a #{location} parameter" do
        parameter = create_param('ids', location, style, false, 'array', 'integer')
        inherited = create_param('ids', location, style, false, 'string', nil)
        deserializer = create_deserializer([parameter], [inherited])

        result = deserializer.public_send(method, { 'ids' => '1,2,3' })

        assert_equal({ 'ids' => ['1', '2', '3'] }, result)
      end
    end

    it 'keeps parameters with the same name in different locations' do
      query_parameter = create_param('ids', 'query', 'form', false, 'array', 'integer')
      header_parameter = create_param('ids', 'header', 'simple', false, 'array', 'integer')
      deserializer = create_deserializer([header_parameter], [query_parameter])

      assert_equal({ 'ids' => ['1', '2'] }, deserializer.deserialize_query_params({ 'ids' => '1,2' }))
      assert_equal({ 'ids' => ['3', '4'] }, deserializer.deserialize_headers({ 'ids' => '3,4' }))
    end
  end

  describe 'array-form type (OpenAPI 3.1)' do
    it 'deserializes form style array with explode=false' do
      param = nullable(create_param('ids', 'query', 'form', false, 'array', 'integer'))
      result = create_deserializer([param]).deserialize_query_params({ 'ids' => '1,2,3' })

      assert_equal({ 'ids' => ['1', '2', '3'] }, result)
    end

    it 'deserializes form style object with explode=true' do
      param = nullable(create_param('filter', 'query', 'form', true, 'object', { 'role' => 'string' }))
      result = create_deserializer([param]).deserialize_query_params({ 'role' => 'admin' })

      assert_equal({ 'filter' => { 'role' => 'admin' } }, result)
    end

    it 'deserializes simple style array' do
      param = nullable(create_param('ids', 'path', 'simple', false, 'array', 'integer'))
      result = create_deserializer([param]).deserialize_path_params({ 'ids' => '1,2,3' })

      assert_equal({ 'ids' => ['1', '2', '3'] }, result)
    end

    it 'deserializes label style array' do
      param = nullable(create_param('ids', 'path', 'label', false, 'array', 'integer'))
      result = create_deserializer([param]).deserialize_path_params({ 'ids' => '.1,2,3' })

      assert_equal({ 'ids' => ['1', '2', '3'] }, result)
    end

    it 'deserializes matrix style array' do
      param = nullable(create_param('ids', 'path', 'matrix', false, 'array', 'integer'))
      result = create_deserializer([param]).deserialize_path_params({ 'ids' => ';ids=1,2,3' })

      assert_equal({ 'ids' => ['1', '2', '3'] }, result)
    end
  end

  private

  def create_deserializer(params, path_item_params = nil)
    path_item = Struct.new(:parameters).new(path_item_params)
    operation = Struct.new(:operation_object, :path_item).new(Struct.new(:parameters).new(params), path_item)
    Committee::SchemaValidator::OpenAPI3::ParameterDeserializer.new(operation)
  end

  def create_param(name, location, style, explode, type, properties_or_items)
    Struct.new(:name, :in, :style, :explode, :schema, :required).new(name, location, style, explode, create_schema(type, properties_or_items), false)
  end

  def create_schema(type, properties_or_items)
    if type == 'object'
      props = properties_or_items.transform_values { |v| Struct.new(:type).new(v) }
      Struct.new(:type, :properties, :items).new(type, props, nil)
    elsif type == 'array'
      Struct.new(:type, :properties, :items).new(type, nil, Struct.new(:type).new(properties_or_items))
    else
      Struct.new(:type, :properties, :items).new(type, nil, nil)
    end
  end

  def pattern_param(name, properties, patterns, location: 'query', style: 'form', explode: true)
    props = properties.transform_values { |v| Struct.new(:type).new(v) }
    pattern_properties = patterns.to_h { |pattern| [pattern, Struct.new(:type).new('string')] }
    schema = Struct.new(:type, :properties, :pattern_properties, :items).new('object', props, pattern_properties, nil)
    Struct.new(:name, :in, :style, :explode, :schema, :required).new(name, location, style, explode, schema, false)
  end

  def nullable(param)
    param.schema.type = [param.schema.type, "null"]
    param
  end
end
