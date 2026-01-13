require 'net/http'
require 'json'
require 'base64'

module SGTool
  module GeminiClient
    
    API_URL_BASE = "https://generativelanguage.googleapis.com/v1beta/models/"

    def self.generate_content(api_key, model_name, prompt, image_path)
      return "Error: API Key is missing." if api_key.nil? || api_key.empty?
      return "Error: Image not found." unless File.exist?(image_path)

      # 1. Encode image
      image_data = File.read(image_path)
      base64_image = Base64.strict_encode64(image_data)
      mime_type = "image/png" # Assuming PNG from SketchUp write_image

      # 2. Prepare JSON body
      uri = URI("#{API_URL_BASE}#{model_name}:generateContent?key=#{api_key}")
      
      request_body = {
        "contents" => [
          {
            "parts" => [
              { "text" => prompt },
              {
                "inline_data" => {
                  "mime_type" => mime_type,
                  "data" => base64_image
                }
              }
            ]
          }
        ]
      }

      # 3. Send Request
      http = Net::HTTP.new(uri.host, uri.port)
      http.use_ssl = true
      
      request = Net::HTTP::Post.new(uri)
      request['Content-Type'] = 'application/json'
      request.body = request_body.to_json

      begin
        response = http.request(request)
        
        if response.code == "200"
          json_response = JSON.parse(response.body)
          # Extract text from response
          # Response structure: candidates[0].content.parts[0].text
          candidates = json_response['candidates']
          if candidates && candidates[0] && candidates[0]['content']
             return candidates[0]['content']['parts'][0]['text']
          else
             return "Error parsing response: #{response.body}"
          end
        else
          return "Error: API call failed with code #{response.code}.\n#{response.body}"
        end
      rescue StandardError => e
        return "Error calling Gemini API: #{e.message}"
      end
    end

  end
end
