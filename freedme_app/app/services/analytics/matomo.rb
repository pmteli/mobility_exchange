require 'net/http'
require 'uri'
module Analytics
  class Matomo
    class Error < StandardError; end
    def post(path, values)
      uri = URI(Configuration.matomo_url + path)
      request = Net::HTTP::Post.new(uri)
      request.set_form_data(values.merge('token_auth' => ENV.fetch('MATOMO_TOKEN')))
      result = Net::HTTP.start(uri.host, uri.port, use_ssl: true, open_timeout: 3, read_timeout: 5, write_timeout: 5) { |http| http.request(request) }
      raise Error, 'Analytics service unavailable' unless result.is_a?(Net::HTTPSuccess)
      result.body
    end
    def track(event, visitor)
      # No client IP or raw UA transmitted; device categories are synthetic, not identifying.
      ua = {'Safari' => 'Mozilla/5.0 Version/17.0 Safari/605.1.15', 'Chrome' => 'Mozilla/5.0 Chrome/120.0.0.0', 'Firefox' => 'Mozilla/5.0 Firefox/120.0', 'Edge' => 'Mozilla/5.0 Edg/120.0'}[event.browser].to_s
      platform = {'iOS' => '(iPhone; CPU iPhone OS 17_0 like Mac OS X) Mobile', 'Android' => '(Linux; Android 14) Mobile', 'Windows' => '(Windows NT 10.0)', 'macOS' => '(Macintosh; Intel Mac OS X 10_15)', 'Linux' => '(X11; Linux x86_64)'}[event.platform].to_s
      ua = ua.sub('Mozilla/5.0', "Mozilla/5.0 #{platform}")
      data = {'idsite' => ENV.fetch('MATOMO_SITE_ID'), 'rec' => '1', 'apiv' => '1', 'cid' => visitor.token,
        'url' => "https://www.freedme.org/analytics-pages/#{event.page}", 'action_name' => event.page,
        'cdt' => event.occurred_at.utc.strftime('%Y-%m-%d %H:%M:%S'), 'ua' => ua, 'cip' => '0.0.0.0', 'bots' => '1'}
      if event.name == 'engagement'
        data['ping'] = '1'
      elsif event.name != 'page_view'
        data.merge!('e_c' => 'FreeDME journeys', 'e_a' => event.name)
        if (search = event.search_details)
          data['e_n'] = [search['category'], search['offer'], search['keyword'] ? 'keyword' : 'no keyword'].join(' / ')
          data['e_v'] = search['total'].to_s
        end
      end
      post('/matomo.php', data)
    end
    def api(method, values = {})
      data = JSON.parse(post('/index.php', values.merge('module' => 'API', 'method' => method, 'format' => 'JSON')))
      raise Error, 'Analytics API failed' if data.is_a?(Hash) && data['result'] == 'error'
      data
    end
    def erase(visitor)
      # Search API returns bounded batches; repeat until no visits remain.
      1000.times do
        visits = api('PrivacyManager.findDataSubjects', 'idSite' => ENV.fetch('MATOMO_SITE_ID'), 'segment' => "visitorId==#{visitor.token}")
        raise Error, 'Unexpected analytics deletion response' unless visits.is_a?(Array)
        return if visits.empty?
        args = {}
        visits.each_with_index do |visit, index|
          args["visits[#{index}][idsite]"] = visit.fetch('idSite').to_s
          args["visits[#{index}][idvisit]"] = visit.fetch('idVisit').to_s
        end
        result = api('PrivacyManager.deleteDataSubjects', args)
        raise Error, 'Analytics deletion not confirmed' unless result.is_a?(Hash) && result.values.all? { |value| value.is_a?(Numeric) }
      end
      raise Error, 'Analytics deletion requires operator review'
    end
  end
end
