require 'net/http'

module Slack

  API_URI = URI(ENV["SLACK_WEBHOOK"])

  def Slack.post(msg)
    Slack.send({ :text => msg, :channel => 'website_notifications' })
  end

  def Slack.website_access(msg)
    Slack.send({ :text => msg, :channel => 'website_access' })
  end

  def Slack.website_scheduling(msg)
    Slack.custom(msg,'website_scheduling')
  end

  def Slack.website_purchases(msg)
    Slack.custom(msg,'website_purchases')
  end

  def Slack.loft(msg)
    Slack.custom(msg,'loft')
  end

  def Slack.custom(message, channel='website_notifications', attachment=nil)
    Slack.send({
      :channel     => channel,
      :text        => message,
      :mrkdwn      => true,
      :username    => 'cosmicdonut',
      :attachments => attachment.nil? ? [] : [ { "text": attachment, "mrkdwn_in": ["text"] } ]
    })
  end

  def Slack.webhook(label, body)
    msg = "#{label}:\r\r"
    Slack.send({ 
      :channel => 'website_notifications', 
      :text => msg, 
      :username => 'cosmicdonut', 
      :mrkdwn => true,     
      :attachments => [
        {   "text": body,
            "mrkdwn_in": ["text"]
        }
      ] 
    })
  end

  def Slack.raw_err(label, message)
    Slack.send({
      :channel => 'website_errors',
      :text => "#{label}: #{message}",
      :username => 'cosmicdonut'
    })
  end

  def Slack.err(label, err, route_path=nil)
    err_class = err.respond_to?(:class) ? err.class.to_s : 'Error'
    err_message = err.respond_to?(:message) ? err.message.to_s : err.to_s
    trace = err.respond_to?(:backtrace) ? Array(err.backtrace) : []
    route_line = route_path && !route_path.to_s.empty? ? "\nRoute: `#{route_path}`" : ''
    msg = "#{label}:\n`#{err_class}: #{err_message}`#{route_line}"

    trace_text = if trace.empty?
      'No backtrace available'
    else
      trace.join("\n")
    end

    Slack.send({ 
      :channel => 'website_errors', 
      :text => msg, 
      :username => 'cosmicdonut', 
      :mrkdwn => true,
      :attachments => [
        {
          "title": "Exception Trace",
          "text": "```#{trace_text}```",
          "mrkdwn_in": ["text"]
        }
      ] 
    })
  end

  def Slack.send(body)
    uri = URI('https://slack.com/api/chat.postMessage')
    res = Net::HTTP.start(uri.hostname, uri.port, :use_ssl => true) do |http|
      headers = {
        'Authorization' => 'Bearer ' + ENV["SLACK_TOKEN"],
        'Content-Type'  => 'application/json'
      }
      req = Net::HTTP::Post.new(uri, headers)
      req.body = body.to_json
      http.request(req)
    rescue Exception => e
      puts "slack post failed"
    end
  end

end