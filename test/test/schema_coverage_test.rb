# frozen_string_literal: true

require "test_helper"

describe Committee::Test::SchemaCoverage do
  before do
    @schema_coverage = Committee::Test::SchemaCoverage.new(open_api_3_coverage_schema)
  end

  describe 'recording coverage' do
    def response_as_str(response)
      [:path, :method, :status].map { |key| response[key] }.join(' ')
    end

    def uncovered_responses
      @schema_coverage.report_flatten[:responses].select { |r| !r[:is_covered] }.map { |r| response_as_str(r) }
    end

    def covered_responses
      @schema_coverage.report_flatten[:responses].select { |r| r[:is_covered] }.map { |r| response_as_str(r) }
    end
    it 'can record and report coverage properly' do
      @schema_coverage.update_response_coverage!('/posts', 'get', '200')
      assert_equal(['/posts get 200',], covered_responses)
      assert_equal(['/threads/{id} get 200', '/posts get 404', '/posts get default', '/posts post 200', '/likes post 200', '/likes delete 200',], uncovered_responses)

      @schema_coverage.update_response_coverage!('/likes', 'post', '200')
      assert_equal(['/posts get 200', '/likes post 200',], covered_responses)
      assert_equal(['/threads/{id} get 200', '/posts get 404', '/posts get default', '/posts post 200', '/likes delete 200',], uncovered_responses)

      @schema_coverage.update_response_coverage!('/likes', 'delete', '200')
      assert_equal(['/posts get 200', '/likes post 200', '/likes delete 200',], covered_responses)
      assert_equal(['/threads/{id} get 200', '/posts get 404', '/posts get default', '/posts post 200',], uncovered_responses)

      @schema_coverage.update_response_coverage!('/posts', 'get', '422')
      assert_equal(['/posts get 200', '/posts get default', '/likes post 200', '/likes delete 200',], covered_responses)
      assert_equal(['/threads/{id} get 200', '/posts get 404', '/posts post 200',], uncovered_responses)

      assert_equal({ '/threads/{id}' => { 'get' => { 'responses' => { '200' => false, }, }, }, '/posts' => { 'get' => { 'responses' => { '200' => true, '404' => false, 'default' => true, }, }, 'post' => { 'responses' => { '200' => false, }, }, }, '/likes' => { 'post' => { 'responses' => { '200' => true, }, }, 'delete' => { 'responses' => { '200' => true, }, }, }, }, @schema_coverage.report)

      @schema_coverage.update_response_coverage!('/posts', 'post', '200')
      @schema_coverage.update_response_coverage!('/posts', 'get', '404')
      @schema_coverage.update_response_coverage!('/threads/{id}', 'get', '200')
      assert_equal(['/threads/{id} get 200', '/posts get 200', '/posts get 404', '/posts get default', '/posts post 200', '/likes post 200', '/likes delete 200',], covered_responses)
      assert_equal([], uncovered_responses)
    end
  end

  describe 'status code ranges' do
    before do
      responses = %w[200 2XX 4XX default].to_h { |status| [status, { 'description' => status }] }
      document = { 'openapi' => '3.0.3', 'info' => { 'title' => 'ranges', 'version' => '1' }, 'paths' => { '/pets' => { 'get' => { 'responses' => responses } } } }
      @schema_coverage = Committee::Test::SchemaCoverage.new(Committee::Drivers.load_from_data(document, parser_options: { strict_reference_validation: true }))
    end

    def covered_statuses
      @schema_coverage.report['/pets']['get']['responses'].select { |_, is_covered| is_covered }.keys
    end

    it 'covers a range with a status that has no definition of its own' do
      @schema_coverage.update_response_coverage!('/pets', 'get', 200)
      assert_equal(['200'], covered_statuses)

      @schema_coverage.update_response_coverage!('/pets', 'get', 201)
      assert_equal(['200', '2XX'], covered_statuses)
    end

    it 'covers default only with a status outside of the ranges' do
      @schema_coverage.update_response_coverage!('/pets', 'get', 404)
      assert_equal(['4XX'], covered_statuses)

      @schema_coverage.update_response_coverage!('/pets', 'get', 500)
      assert_equal(['4XX', 'default'], covered_statuses)
    end
  end

  describe 'OpenAPI 3.2' do
    it 'reports query and additionalOperations operations' do
      schema_coverage = Committee::Test::SchemaCoverage.new(open_api_3_2_schema)
      schema_coverage.update_response_coverage!('/items', 'QUERY', '200')
      schema_coverage.update_response_coverage!('/items', 'PURGE', '204')

      report = schema_coverage.report
      assert_equal({ 'responses' => { '200' => true } }, report['/items']['query'])
      assert_equal({ 'responses' => { '204' => true } }, report['/items']['PURGE'])
      assert_equal({ 'responses' => { '204' => false } }, report['/items']['purge'])
    end

    it 'keeps an additionalOperations method apart from a standard one that differs only in case' do
      schema_coverage = Committee::Test::SchemaCoverage.new(open_api_3_2_schema)
      schema_coverage.update_response_coverage!('/versions', 'Get', '200')

      report = schema_coverage.report
      assert_equal({ 'responses' => { '200' => true } }, report['/versions']['Get'])
      assert_equal({ 'responses' => { '200' => false } }, report['/versions']['get'])

      schema_coverage.update_response_coverage!('/versions', 'GET', '200')
      assert_equal({ 'responses' => { '200' => true } }, schema_coverage.report['/versions']['get'])
    end

    it 'reports a method name containing ~ as covered' do
      schema_coverage = Committee::Test::SchemaCoverage.new(open_api_3_2_schema)
      schema_coverage.update_response_coverage!('/versions', 'SYNC~V2', '200')

      report = schema_coverage.report
      assert_equal({ 'responses' => { '200' => true } }, report['/versions']['SYNC~V2'])
      refute report['/versions'].key?('SYNC~0V2')
    end
  end

  describe '.merge_report' do
    it 'can merge 2 coverage reports together' do
      report = Committee::Test::SchemaCoverage.merge_report({ '/posts' => { 'get' => { 'responses' => { '200' => true, '404' => false, }, }, 'post' => { 'responses' => { '200' => false, }, }, }, '/likes' => { 'post' => { 'responses' => { '200' => true, }, }, }, }, { '/posts' => { 'get' => { 'responses' => { '200' => true, '404' => true, }, }, 'post' => { 'responses' => { '200' => false, }, }, }, '/likes' => { 'post' => { 'responses' => { '200' => false, '400' => false, }, }, }, '/users' => { 'get' => { 'responses' => { '200' => true, }, }, }, },)

      assert_equal({ '/posts' => { 'get' => { 'responses' => { '200' => true, '404' => true, }, }, 'post' => { 'responses' => { '200' => false, }, }, }, '/likes' => { 'post' => { 'responses' => { '200' => true, '400' => false, }, }, }, '/users' => { 'get' => { 'responses' => { '200' => true, }, }, }, }, report)
    end
  end
end
