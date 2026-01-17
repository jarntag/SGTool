require 'net/http'
require 'json'
require 'base64'
require 'uri'

module SGTool
  module GeminiClient
    
    API_HOST = 'https://generativelanguage.googleapis.com'
    API_VERSION = 'v1beta'

    def self.models_base_url
      "#{API_HOST}/#{API_VERSION}/models"
    end

    def self.extract_model_names_from_list_response(json)
      models = json['models']
      return [] unless models.is_a?(Array)

      models.map { |m|
        name = m.is_a?(Hash) ? m['name'].to_s : ''
        name.sub(/^models\//, '')
      }.reject(&:empty?).uniq
    end

    def self.image_model?(model_name)
      name = model_name.to_s
      name.include?('-image') || name.include?('image-preview')
    end

    def self.extract_parts_from_generate_content_response(json)
      candidates = json.is_a?(Hash) ? json['candidates'] : nil
      content = candidates.is_a?(Array) && candidates[0].is_a?(Hash) ? candidates[0]['content'] : nil
      parts = content.is_a?(Hash) ? content['parts'] : nil
      parts.is_a?(Array) ? parts : []
    end

    def self.extract_text_from_parts(parts)
      parts.map { |p|
        p.is_a?(Hash) ? p['text'].to_s : ''
      }.reject(&:empty?).join("\n")
    end

    def self.extract_first_image_from_parts(parts)
      parts.each do |p|
        next unless p.is_a?(Hash)
        inline = p['inlineData'] || p['inline_data']
        next unless inline.is_a?(Hash)
        mime = (inline['mimeType'] || inline['mime_type']).to_s
        data = inline['data'].to_s
        next if mime.empty? || data.empty?
        return { 'mime_type' => mime, 'data' => data }
      end
      nil
    end

    def self.mime_type_for_path(path)
      begin
        header = File.binread(path.to_s, 16)

        # JPEG
        return 'image/jpeg' if header && header.bytes[0, 3] == [0xFF, 0xD8, 0xFF]

        # PNG
        png_sig = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
        return 'image/png' if header && header.bytes[0, 8] == png_sig

        # WEBP (RIFF....WEBP)
        if header && header.bytes[0, 4] == [0x52, 0x49, 0x46, 0x46] && header.bytes[8, 4] == [0x57, 0x45, 0x42, 0x50]
          return 'image/webp'
        end

        # BMP
        return 'image/bmp' if header && header.bytes[0, 2] == [0x42, 0x4D]
      rescue StandardError
        # Fall back to extension-based detection.
      end

      ext = File.extname(path.to_s).downcase
      return 'image/jpeg' if ext == '.jpg' || ext == '.jpeg'
      return 'image/webp' if ext == '.webp'
      return 'image/png' if ext == '.png'
      'application/octet-stream'
    end

    # Lightweight API key validation.
    # If model_name is provided, checks that model endpoint is accessible.
    # Returns a user-facing string ("OK: ..." or "Error: ...").
    def self.test_api_key(api_key, model_name = nil)
      return "Error: API Key is missing." if api_key.nil? || api_key.to_s.strip.empty?

      api_key = api_key.to_s.strip
      path = if model_name && !model_name.to_s.strip.empty?
               # Check specific model access
               "#{models_base_url}/#{URI.encode_www_form_component(model_name.to_s.strip)}"
             else
               # Fallback to listing models
               "#{models_base_url}"
             end

      uri = URI(path)
      http = Net::HTTP.new(uri.host, uri.port)
      http.use_ssl = true

      request = Net::HTTP::Get.new(uri)
      request['Content-Type'] = 'application/json'
      request['x-goog-api-key'] = api_key

      begin
        response = http.request(request)
        if response.code == '200'
          return model_name && !model_name.to_s.strip.empty? ? "OK: API key ใช้งานได้ และเข้าถึง model '#{model_name}' ได้" : "OK: API key ใช้งานได้"
        end

        begin
          json_error = JSON.parse(response.body)
          message = json_error.dig('error', 'message').to_s
          reason = nil
          details = json_error.dig('error', 'details')
          if details.is_a?(Array)
            info = details.find { |d| d.is_a?(Hash) && d['reason'] }
            reason = info['reason'] if info
          end

          if reason == 'API_KEY_INVALID' || message.downcase.include?('api key not valid')
            return "Error: API key ไม่ถูกต้อง (API_KEY_INVALID)\nรับคีย์ได้ที่: https://aistudio.google.com/app/apikey"
          end

          if response.code == '404' && model_name && !model_name.to_s.strip.empty?
            # Try to list models to confirm the key is valid and show alternatives.
            begin
              list_uri = URI("#{models_base_url}")
              list_http = Net::HTTP.new(list_uri.host, list_uri.port)
              list_http.use_ssl = true
              list_req = Net::HTTP::Get.new(list_uri)
              list_req['Content-Type'] = 'application/json'
              list_req['x-goog-api-key'] = api_key
              list_resp = list_http.request(list_req)

              if list_resp.code == '200'
                list_json = JSON.parse(list_resp.body)
                names = extract_model_names_from_list_response(list_json)
                sample = names.first(8)
                sample_text = sample.empty? ? "(ไม่พบรายการ model จาก API)" : sample.join("\n- ")
                return "Error: API key ใช้งานได้ แต่ไม่พบ/ไม่สามารถใช้ model '#{model_name}' (HTTP 404)\n\nลองเปลี่ยนเป็น model ที่คีย์นี้เข้าถึงได้ เช่น:\n- #{sample_text}\n\nหมายเหตุ: บาง model (โดยเฉพาะ image preview/generation) อาจต้องใช้ API/สิทธิ์คนละแบบ หรืออาจไม่เปิดให้ใช้ในโปรเจกต์นี้"
              end
            rescue StandardError
              # Ignore and fall back to a simpler message.
            end

            return "Error: API key ใช้งานได้ แต่ไม่พบ/ไม่สามารถใช้ model '#{model_name}' (HTTP 404)\nลองเปลี่ยน model ใน Settings เป็น gemini-1.5-flash หรือ model อื่นที่รองรับ"
          end

          return "Error: API call failed with code #{response.code}.\n#{message.empty? ? response.body : message}"
        rescue StandardError
          return "Error: API call failed with code #{response.code}.\n#{response.body}"
        end
      rescue StandardError => e
        return "Error calling Gemini API: #{e.message}"
      end
    end

    def self.generate_content(api_key, model_name, prompt, image_path)
      return "Error: API Key is missing." if api_key.nil? || api_key.empty?
      return "Error: Image not found." unless File.exist?(image_path)

      # 1. Encode image
      begin
        image_data = File.binread(image_path)
      rescue StandardError => e
        return "Error: ไม่สามารถอ่านไฟล์ภาพได้ (#{e.message})\nลองจับภาพใหม่อีกครั้ง"
      end
      if image_data.nil? || image_data.bytesize < 1024
        return "Error: ไฟล์ภาพมีขนาดเล็กเกินไปหรือเสียหาย (#{image_data ? image_data.bytesize : 0} bytes)\nลองจับภาพใหม่ หรือเปลี่ยนเป็น JPG/PNG ใหม่"
      end
      base64_image = Base64.strict_encode64(image_data)
      mime_type = mime_type_for_path(image_path)

      # Check file size (Gemini has limits, typically 20MB for images)
      file_size_mb = image_data.bytesize / (1024.0 * 1024.0)
      
      begin
        puts "SGTool: Gemini upload model=#{model_name} mime=#{mime_type} size=#{file_size_mb.round(2)}MB bytes=#{image_data.bytesize} path=#{image_path}"
        puts "SGTool: Image first 16 bytes: #{image_data.bytes[0...16].inspect}"
      rescue StandardError => e
        puts "SGTool: Debug output error: #{e.message}"
      end

      # Validate MIME type
      if mime_type == 'application/octet-stream' || mime_type == 'image/bmp'
        return "Error: ไฟล์ภาพที่ได้มาอาจไม่ใช่ PNG/JPG/WEBP ที่ Gemini รองรับ (mime=#{mime_type})\nลองตั้งค่าให้จับภาพเป็น PNG หรือ JPG แล้วลองใหม่"
      end
      
      # Check file size
      if file_size_mb > 20
        return "Error: ไฟล์ภาพใหญ่เกินไป (#{file_size_mb.round(2)} MB)\nGemini API รองรับไฟล์ภาพไม่เกิน 20 MB\nลองลดความละเอียดภาพ หรือเปลี่ยนรูปแบบเป็น JPG"
      end

      # 2. Prepare JSON body (v1beta)
      uri = URI("#{models_base_url}/#{model_name}:generateContent")

      inline_part = {
        'inlineData' => {
          'mimeType' => mime_type,
          'data' => base64_image
        }
      }

      text_part = { 'text' => prompt.to_s }

      # Some image models are more reliable with image-first ordering.
      prefer_image_first = image_model?(model_name)

      build_request_body = lambda do |image_first|
        ordered_parts = image_first ? [inline_part, text_part] : [text_part, inline_part]
        body = {
          'contents' => [
            {
              'role' => 'user',
              'parts' => ordered_parts
            }
          ]
        }

        if image_model?(model_name)
          body['generationConfig'] = {
            'responseModalities' => ['TEXT', 'IMAGE']
          }
        end

        body
      end

      request_body = build_request_body.call(prefer_image_first)

      send_request = lambda do |body|
        http = Net::HTTP.new(uri.host, uri.port)
        http.use_ssl = true
        http.open_timeout = 15
        http.read_timeout = 90

        request = Net::HTTP::Post.new(uri)
        request['Content-Type'] = 'application/json'
        request['x-goog-api-key'] = api_key.to_s.strip
        request.body = body.to_json

        http.request(request)
      end

      begin
        response = send_request.call(request_body)
        
        if response.code == "200"
          json_response = JSON.parse(response.body)
          parts = extract_parts_from_generate_content_response(json_response)
          image = extract_first_image_from_parts(parts)
          text = extract_text_from_parts(parts)

          if image
            return {
              'type' => 'image',
              'mime_type' => image['mime_type'],
              'data' => image['data'],
              'text' => text
            }
          end

          return text unless text.to_s.empty?
          return "Error parsing response: #{response.body}"
        else
          # Try to extract structured error info for better UX.
          begin
            json_error = JSON.parse(response.body)
            reason = nil
            message = json_error.dig('error', 'message').to_s
            details = json_error.dig('error', 'details')
            if details.is_a?(Array)
              info = details.find { |d| d.is_a?(Hash) && d['reason'] }
              reason = info['reason'] if info
            end

            if reason == 'API_KEY_INVALID' || message.downcase.include?('api key not valid')
              return "Error: API key ไม่ถูกต้อง (API_KEY_INVALID)\nกรุณาไปที่ Plugins → SGTool → ⚙️ Settings หรือ 🔑 ตั้งค่า API Key เพื่อใส่คีย์ใหม่\nรับคีย์ได้ที่: https://aistudio.google.com/app/apikey"
            end

            if response.code == '404'
              return "Error: ไม่พบ/ไม่สามารถใช้ model '#{model_name}' (HTTP 404)\nกรุณาเปิด Settings แล้วเปลี่ยนเป็น model ที่รองรับ (เช่น gemini-1.5-flash)"
            end

            if response.code == '400' && (message.include?('Unable to process input image') || reason == 'INVALID_ARGUMENT')
              # One automatic retry with swapped part ordering (often fixes strict parsers)
              puts "SGTool: Got INVALID_ARGUMENT, trying alternate part ordering..."
              begin
                alternate_body = build_request_body.call(!prefer_image_first)
                retry_resp = send_request.call(alternate_body)
                if retry_resp.code == '200'
                  puts "SGTool: Retry successful with alternate ordering!"
                  json_response = JSON.parse(retry_resp.body)
                  parts = extract_parts_from_generate_content_response(json_response)
                  image = extract_first_image_from_parts(parts)
                  text = extract_text_from_parts(parts)

                  if image
                    return {
                      'type' => 'image',
                      'mime_type' => image['mime_type'],
                      'data' => image['data'],
                      'text' => text
                    }
                  end

                  return text unless text.to_s.empty?
                  return "Error parsing response: #{retry_resp.body}"
                else
                  puts "SGTool: Retry failed with code #{retry_resp.code}"
                end
              rescue StandardError => e
                puts "SGTool: Retry error: #{e.class} - #{e.message}"
                # Ignore retry errors and fall back to guidance below.
              end

              # Build helpful error message based on context
              error_msg = "Error: ไม่สามารถประมวลผลภาพที่ส่งเข้าไปได้ (INVALID_ARGUMENT)\n"
              error_msg += "\nรายละเอียด: #{message}" unless message.empty?
              error_msg += "\n\nสาเหตุที่เป็นไปได้:\n"
              error_msg += "1. Model '#{model_name}' อาจไม่รองรับ image-to-image generation\n"
              error_msg += "2. รูปแบบหรือขนาดของภาพไม่เข้ากับ model นี้\n"
              error_msg += "3. API มีปัญหาชั่วคราว\n"
              error_msg += "\nแนวทางแก้:\n"
              
              if image_model?(model_name)
                error_msg += "✓ ลองเปลี่ยนเป็น 'gemini-2.0-flash-exp' (รองรับ image generation ดี)\n"
                error_msg += "✓ หรือ 'imagen-3.0-generate-001' (โหมด generate เฉพาะ)\n"
              else
                error_msg += "✓ สำหรับวิเคราะห์: ใช้ 'gemini-2.0-flash-exp' หรือ 'gemini-1.5-pro'\n"
                error_msg += "✓ สำหรับสร้างภาพ: ใช้ 'imagen-3.0-generate-001'\n"
              end
              
              error_msg += "✓ ลดขนาดภาพ หรือลองบันทึกเป็น JPG/PNG ใหม่\n"
              error_msg += "\nไฟล์ debug: #{File.basename(image_path)} (#{file_size_mb.round(2)} MB, #{mime_type})"
              
              return error_msg
            end
          rescue StandardError
            # Fall back to raw error output below.
          end

          return "Error: API call failed with code #{response.code}.\n#{response.body}"
        end
      rescue StandardError => e
        return "Error calling Gemini API: #{e.message}"
      end
    end

  end
end
