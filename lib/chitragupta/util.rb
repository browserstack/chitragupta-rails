require "socket"
require "json"
require "uri"

module Chitragupta
  module Util
    extend self

    def sanitize_keys(log_level, timestamp, message)
      data = initialize_data(message)

      data[:log][:level] = log_level
      data[:meta][:timestamp] = timestamp

      return "#{data.to_json.to_s}\n"
    end

    def called_as_rails_server?
      # Rails::Server works in development mode whereas ::PhusionPassenger in production environment
      return (defined?(Rails::Server) || defined?(::PhusionPassenger)) && true || false
    end

    def called_as_rack_server?
      # Check if its called using rack up and Rack server is defined to log for rack
      return File.basename($PROGRAM_NAME) == "rackup" && defined?(Rack::Server)
    end

    def called_as_sidekiq?
      return false unless defined?(::Sidekiq)

      return !!::Sidekiq.server?
    end

    def called_as_rake?
      return File.basename($PROGRAM_NAME) == 'rake'
    end

    def called_as_console?
      return defined?(Rails::Console) && true || false
    end

    def trim_long_string(input_str, limit)
      return input_str.slice(0, limit)
    end

    private
    def filtered_key?(key)
      name = key.to_s.downcase
      Chitragupta.filter_keys.any? { |filter_key| name.include?(filter_key.to_s.downcase) }
    end

    def filter_params(value)
      case value
      when Hash
        value.each_with_object({}) do |(key, val), filtered|
          filtered[key] = filtered_key?(key) ? Chitragupta::Constants::FILTERED_VALUE : filter_params(val)
        end
      when Array
        value.map { |val| filter_params(val) }
      else
        value
      end
    end

    def populate_server_data(data, message)
      data[:data][:request] = {}
      data[:data][:response] = {}
      data[:data][:request][:method] = Chitragupta.payload[:method]
      data[:data][:request][:endpoint] = Chitragupta.payload[:path]
      data[:data][:request][:ip] = Chitragupta.payload[:ip]
      data[:data][:request][:id] = Chitragupta.payload[:request_id]
      data[:data][:request][:user_id] = Chitragupta.payload[:user_id]
      params = Chitragupta.payload[:params]
      data[:data][:request][:params] = params.is_a?(String) ? params : filter_params(params).to_json

      data[:data][:response][:status] = message[:status] rescue nil
      data[:data][:response][:duration] = message[:duration] rescue nil

      data[:meta][:format][:category] = Chitragupta::Categories::SERVER
      data[:meta][:format][:version] = Chitragupta::FormatVersions::SERVER
      data[:meta][:host] = Socket.gethostname

      data[:log][:id] ||= Chitragupta.payload[:log_id]
    end

    def populate_rails_server_data(data, message)
      populate_server_data(data, message)
      data[:data][:request][:controller] = Chitragupta.payload[:controller]
      data[:data][:request][:action] = Chitragupta.payload[:action]

      data[:data][:response][:view_rendering_duration] = message[:view] rescue nil
      data[:data][:response][:db_query_duration] = message[:db] rescue nil
    end

    def filter_string_params(params)
      return params if params.empty?
      return filter_params(JSON.parse(params)).to_json if params.start_with?("{", "[")
      return Chitragupta::Constants::FILTERED_VALUE unless params.include?("=")
      URI.decode_www_form(params).map do |key, val|
        filtered_key?(key) ? "#{URI.encode_www_form_component(key)}=#{Chitragupta::Constants::FILTERED_VALUE}" : URI.encode_www_form([[key, val]])
      end.join("&")
    rescue JSON::ParserError, ArgumentError
      Chitragupta::Constants::FILTERED_VALUE
    end

    def populate_ruby_server_data(data, message)
      populate_server_data(data, message)
      # Rails string params are already filtered and cut at 10,000 chars, so only Rack strings are parsed here.
      params = Chitragupta.payload[:params]
      data[:data][:request][:params] = filter_string_params(params) if params.is_a?(String)
    end

    def populate_task_data(data, message)
      data[:data][:name] = Rake.application.current_task
      data[:data][:execution_id] = Rake.application.execution_id

      data[:meta][:format][:category] = Chitragupta::Categories::PROCESS
      data[:meta][:format][:version] = Chitragupta::FormatVersions::PROCESS
      data[:meta][:host] = Socket.gethostname
    end

    def populate_worker_data(data, message)
      data[:meta][:format][:category] = Chitragupta::Categories::WORKER
      data[:meta][:format][:version] = Chitragupta::FormatVersions::WORKER
      data[:meta][:host] = Socket.gethostname

      data[:data][:thread_id] = Chitragupta::Constants::THREAD_ID_PREFIX + Thread.current.object_id.to_s(36)
      if Thread.current[:sidekiq_context].nil?
        return
      end
      if Thread.current[:sidekiq_context].is_a?(Hash)
        data[:data][:job_id] = Thread.current[:sidekiq_context][:jid]
        data[:data][:worker_name] = Thread.current[:sidekiq_context][:class]
      else
        worker_name, job_id = Thread.current[:sidekiq_context][0].split
        data[:data][:job_id] = job_id
        data[:data][:worker_name] = worker_name
      end
    end

    def initialize_data(message)
      data = {}
      data[:data] = {}

      if message.is_a?(Hash)
        data[:log] = message[:log] || {}
        data[:meta] = message[:meta] || {}
      else
        data[:log] = {}
        data[:meta] = {}
        data[:log][:dynamic_data] = message.is_a?(String) ? message : message.inspect if message
      end

      data[:meta][:format] ||= {}
      begin
        if called_as_rails_server?
          populate_rails_server_data(data, message)
        elsif called_as_rack_server?
          populate_ruby_server_data(data, message)
        elsif called_as_rake?
          populate_task_data(data, message)
        elsif called_as_sidekiq?
          populate_worker_data(data, message)
        end

        data[:log][:dynamic_data] = trim_long_string(data[:log][:dynamic_data], Chitragupta::Constants::FIELD_LENGTH_LIMITS[:dynamic_data]) rescue nil
        data[:data][:request][:params] = trim_long_string(data[:data][:request][:params], Chitragupta::Constants::FIELD_LENGTH_LIMITS[:params]) rescue nil
      rescue; end
      return data
    end

  end
end
