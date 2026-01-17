require 'sketchup.rb'
require 'json'
require 'base64'

# Load other modules
Sketchup.require File.join(File.dirname(__FILE__), 'settings')
Sketchup.require File.join(File.dirname(__FILE__), 'gemini_client')

module SGTool
  module Main
    
    # Store toolbar reference for cleanup
    @toolbar = nil

    def self.file_ok?(path)
      return false unless File.exist?(path)
      File.size(path) > 8_000
    rescue StandardError
      false
    end

    def self.normalize_path(path)
      p = File.expand_path(path.to_s)
      if (defined?(Sketchup) && Sketchup.platform == :platform_win) || (RUBY_PLATFORM =~ /mswin|mingw/i)
        p = p.tr('/', '\\')
      end
      p
    rescue StandardError
      path.to_s
    end

    def self.try_write_image(view, path, width, height, antialias, compression = nil)
      begin
        path = normalize_path(path)
        ok = if compression.nil?
               view.write_image(path, width, height, antialias)
             else
               view.write_image(path, width, height, antialias, compression)
             end
        size = (File.exist?(path) ? File.size(path) : 0) rescue 0
        puts "SGTool: write_image ok=#{ok} exists=#{File.exist?(path)} size=#{size} path=#{path}"
        return ok && file_ok?(path)
      rescue => e
        puts "SGTool: write_image error - #{e.class}: #{e.message}"
        return false
      end
    end

    def self.try_reencode_image(input_path, output_path)
      return false unless defined?(Sketchup::ImageRep)

      begin
        rep = Sketchup::ImageRep.new
        rep.load_file(normalize_path(input_path))
        rep.save_file(normalize_path(output_path))
        ok = file_ok?(output_path)
        puts "SGTool: ImageRep re-encode ok=#{ok} out=#{output_path}"
        ok
      rescue => e
        puts "SGTool: ImageRep re-encode error - #{e.class}: #{e.message}"
        false
      end
    end
    
    def self.hello_world
      UI.messagebox("Hello World from SGTool!")
    end
    
    def self.capture_and_analyze
      # Check if API key is set
      api_key = Settings.get_api_key
      if api_key.nil? || api_key.empty?
        UI.messagebox("กรุณาตั้งค่า API Key ก่อนใช้งาน\nไปที่ Plugins → SGTool → Settings")
        return
      end
      
      # Get mode
      mode = Settings.get_mode
      action_text = mode == 'generate' ? 'สร้างภาพ' : 'วิเคราะห์'
      
      # Get active view
      view = Sketchup.active_model.active_view
      if view.nil?
        UI.messagebox("ไม่สามารถเข้าถึง view ได้")
        return
      end

      model = Sketchup.active_model
      
      # Create temp file path (unique to avoid collisions/locks)
      temp_dir = normalize_path(ENV['TEMP'] || ENV['TMP'] || '/tmp')
      stamp = Time.now.strftime('%Y%m%d_%H%M%S')
      nonce = rand(1000..9999)
      base_name = "sgtool_capture_#{stamp}_#{nonce}"
      # For image-to-image generation, prefer JPEG (no alpha; usually smaller and more compatible).
      preferred_ext = (mode == 'generate') ? 'jpg' : 'png'
      temp_path = normalize_path(File.join(temp_dir, "#{base_name}.#{preferred_ext}"))

      begin
        # Capture 2D graphic from the current view.
        # NOTE: In SketchUp Ruby API, exporting 2D images is done via view.write_image.
        UI.messagebox("กำลังสร้างภาพ 2D จากมุมมองปัจจุบัน...")

        export_width  = (mode == 'generate') ? 1024 : 1920
        export_height = (mode == 'generate') ? 768  : 1080

        candidates = []
        candidates << [preferred_ext, temp_path]
        alt_ext = (preferred_ext == 'jpg') ? 'png' : 'jpg'
        alt_path = normalize_path(File.join(temp_dir, "#{base_name}.#{alt_ext}"))
        candidates << [alt_ext, alt_path]

        success = false
        used_path = temp_path

        candidates.each do |ext, path|
          path = normalize_path(path)
          puts "SGTool: Trying view.write_image to #{path}"
          if mode == 'generate'
            compression = (ext == 'jpg') ? 0.9 : nil
            ok = self.try_write_image(view, path, export_width, export_height, true, compression)
          else
            ok = self.try_write_image(view, path, export_width, export_height, true)
          end
          if ok
            success = true
            used_path = path
            break
          end
        end
        
        unless success
          UI.messagebox("ไม่สามารถสร้างไฟล์ภาพได้")
          return
        end

        # Keep a predictable copy for debugging in TEMP.
        begin
          last_path = normalize_path(File.join(temp_dir, "sgtool_last_capture#{File.extname(used_path)}"))
          File.binwrite(last_path, File.binread(used_path))
          puts "SGTool: Saved debug copy to #{last_path}"
        rescue => e
          puts "SGTool: Could not save debug copy - #{e.class}: #{e.message}"
        end

        # Show preview + prompt UI before sending to AI
        self.show_capture_preview_dialog(used_path)
        return
        
      rescue => e
        UI.messagebox("เกิดข้อผิดพลาด: #{e.message}")
        File.delete(temp_path) if File.exist?(temp_path)
      end
    end

    def self.show_capture_preview_dialog(image_path)
      unless File.exist?(image_path)
        UI.messagebox("Error: ไม่พบไฟล์ภาพที่จับได้")
        return
      end

      api_key = Settings.get_api_key
      if api_key.nil? || api_key.to_s.strip.empty?
        UI.messagebox("กรุณาตั้งค่า API Key ก่อนใช้งาน\nไปที่ Extensions → SGTool → ⚙️ Settings")
        return
      end

      model_name = Settings.get_model_name
      prompt = Settings.get_prompt

      begin
        mime = GeminiClient.mime_type_for_path(image_path)
      rescue StandardError
        mime = 'image/png'
      end

      image_b64 = Base64.strict_encode64(File.binread(image_path))
      data_uri = "data:#{mime};base64,#{image_b64}"

      # Build model options from Settings::MODELS
      model_groups = nil
      begin
        model_groups = Settings::MODELS
      rescue StandardError
        model_groups = {
          'Models' => [model_name]
        }
      end

      options_html = model_groups.map { |label, models|
        inner = Array(models).map { |m|
          selected = (m.to_s == model_name.to_s) ? 'selected' : ''
          "<option value=\"#{m}\" #{selected}>#{m}</option>"
        }.join("\n")
        "<optgroup label=\"#{label}\">\n#{inner}\n</optgroup>"
      }.join("\n")

      begin
        dialog = UI::HtmlDialog.new(
          {
            :dialog_title => "SGTool — Preview & Prompt",
            :preferences_key => "com.sarengroup.sgtool.capture_preview",
            :scrollable => true,
            :resizable => true,
            :width => 860,
            :height => 620,
            :min_width => 760,
            :min_height => 560,
            :style => UI::HtmlDialog::STYLE_DIALOG
          }
        )
      rescue => e
        UI.messagebox("Error: ไม่สามารถเปิดหน้าพรีวิวได้: #{e.message}")
        return
      end

      html = <<-HTML
        <!DOCTYPE html>
        <html>
        <head>
          <meta charset="UTF-8" />
          <style>
            body { font-family: 'Segoe UI', Tahoma, sans-serif; margin: 0; background: #0b1220; color: #e5e7eb; }
            .wrap { display: grid; grid-template-columns: 1.3fr 1fr; gap: 14px; padding: 14px; height: calc(100vh - 28px); box-sizing: border-box; }
            .panel { background: #111827; border: 1px solid rgba(255,255,255,0.08); border-radius: 12px; overflow: hidden; }
            .panel h3 { margin: 0; padding: 12px 14px; font-size: 14px; background: rgba(255,255,255,0.04); border-bottom: 1px solid rgba(255,255,255,0.08); }
            .imgBox { display: flex; align-items: center; justify-content: center; padding: 12px; height: calc(100% - 46px); box-sizing: border-box; }
            img { max-width: 100%; max-height: 100%; border-radius: 10px; box-shadow: 0 10px 30px rgba(0,0,0,0.45); background: #0b1220; }
            .form { padding: 12px 14px; }
            label { display:block; font-size: 12px; opacity: 0.9; margin-top: 10px; margin-bottom: 6px; }
            select, textarea { width: 100%; box-sizing: border-box; border-radius: 10px; border: 1px solid rgba(255,255,255,0.12); background: #0b1220; color: #e5e7eb; padding: 10px; font-size: 13px; }
            textarea { min-height: 220px; resize: vertical; }
            .hint { font-size: 12px; opacity: 0.8; margin-top: 8px; line-height: 1.4; }
            .btnRow { display:flex; gap: 10px; margin-top: 14px; }
            button { border: none; border-radius: 10px; padding: 10px 12px; font-weight: 600; cursor: pointer; font-size: 13px; }
            .btnPrimary { background: #3b82f6; color: white; flex: 1; }
            .btnSecondary { background: rgba(255,255,255,0.08); color: #e5e7eb; }
            .btnDanger { background: rgba(239,68,68,0.2); color: #fecaca; border: 1px solid rgba(239,68,68,0.25); }
            .status { margin-top: 10px; font-size: 12px; opacity: 0.85; }
            .spinner { display:inline-block; width: 14px; height: 14px; border: 2px solid rgba(255,255,255,0.25); border-top-color: #3b82f6; border-radius: 999px; animation: spin 1s linear infinite; vertical-align: -2px; margin-right: 8px; }
            @keyframes spin { from { transform: rotate(0deg); } to { transform: rotate(360deg); } }
          </style>
        </head>
        <body>
          <div class="wrap">
            <div class="panel">
              <h3>Captured Image Preview</h3>
              <div class="imgBox">
                <img id="preview" />
              </div>
            </div>
            <div class="panel">
              <h3>Prompt & Model</h3>
              <div class="form">
                <label for="modelName">Model</label>
                <select id="modelName">#{options_html}</select>
                <div class="hint" id="modeHint"></div>

                <label for="prompt">Prompt</label>
                <textarea id="prompt"></textarea>

                <div class="btnRow">
                  <button class="btnSecondary" onclick="openSettings()">⚙️ Settings</button>
                  <button class="btnDanger" onclick="cancel()">Cancel</button>
                  <button class="btnPrimary" id="sendBtn" onclick="send()">Send to AI</button>
                </div>
                <div class="status" id="status"></div>
              </div>
            </div>
          </div>

          <script>
            const dataUri = #{data_uri.to_json};
            const initialPrompt = #{prompt.to_json};
            const initialModel = #{model_name.to_json};

            const preview = document.getElementById('preview');
            const promptEl = document.getElementById('prompt');
            const modelEl = document.getElementById('modelName');
            const modeHint = document.getElementById('modeHint');
            const status = document.getElementById('status');
            const sendBtn = document.getElementById('sendBtn');

            let progressTimer = null;

            preview.src = dataUri;
            promptEl.value = initialPrompt;
            modelEl.value = initialModel;

            function updateHint() {
              const m = (modelEl.value || '').toLowerCase();
              const isImage = m.includes('-image') || m.includes('image-preview');
              modeHint.textContent = isImage
                ? 'Image-to-image mode: อธิบายสิ่งที่อยากให้ AI ปรับ/สร้างจากภาพ (แสง, วัสดุ, สไตล์ ฯลฯ)'
                : 'Analyze mode: อธิบายสิ่งที่อยากให้ AI วิเคราะห์จากภาพ';
            }
            modelEl.addEventListener('change', updateHint);
            updateHint();

            function setBusy(isBusy) {
              sendBtn.disabled = !!isBusy;
              modelEl.disabled = !!isBusy;
              promptEl.disabled = !!isBusy;
            }

            function setStatus(text, busy) {
              if (busy) {
                status.innerHTML = '<span class="spinner"></span>' + (text || 'Working...');
              } else {
                status.textContent = text || '';
              }
            }

            function startProgress(baseText) {
              stopProgress();
              let dots = 0;
              setBusy(true);
              progressTimer = setInterval(function() {
                dots = (dots + 1) % 4;
                const suffix = '.'.repeat(dots);
                setStatus((baseText || 'Sending to AI') + suffix, true);
              }, 350);
            }

            function stopProgress(finalText) {
              if (progressTimer) {
                clearInterval(progressTimer);
                progressTimer = null;
              }
              setBusy(false);
              if (finalText !== undefined) {
                setStatus(finalText, false);
              }
            }

            function openSettings() {
              if (window.sketchup && sketchup.openSettings) {
                sketchup.openSettings('');
              }
            }

            function cancel() {
              if (window.sketchup && sketchup.cancelPreview) {
                sketchup.cancelPreview('');
              }
            }

            function send() {
              startProgress('Sending to AI');
              const payload = {
                model_name: modelEl.value,
                prompt: promptEl.value
              };
              if (window.sketchup && sketchup.sendToAI) {
                sketchup.sendToAI(JSON.stringify(payload));
              }
            }

            // Called by Ruby
            window.sgtool = {
              startProgress: function(text) { startProgress(text || 'Sending to AI'); },
              stopProgress: function(text) { stopProgress(text || 'Done'); },
              setError: function(text) {
                stopProgress();
                status.textContent = text || 'Error';
              }
            };
          </script>
        </body>
        </html>
      HTML

      dialog.set_html(html)

      dialog.add_action_callback('openSettings') do |_ctx, _|
        Settings.show_dialog
      end

      dialog.add_action_callback('cancelPreview') do |_ctx, _|
        begin
          dialog.close
        rescue StandardError
        end
      end

      dialog.add_action_callback('sendToAI') do |_ctx, payload|
        data = {}
        begin
          data = JSON.parse(payload.to_s)
        rescue StandardError
          data = {}
        end

        chosen_model = data['model_name'].to_s.strip
        chosen_prompt = data['prompt'].to_s

        if chosen_model.empty?
          UI.messagebox('กรุณาเลือก Model')
          next
        end
        if chosen_prompt.strip.empty?
          UI.messagebox('กรุณาใส่ Prompt')
          next
        end

        # Persist last used model/prompt for convenience.
        begin
          Settings.save_settings({ 'model_name' => chosen_model, 'prompt' => chosen_prompt })
        rescue StandardError
        end

        # Keep dialog open and run the API call on a timer so the UI can update.
        begin
          dialog.execute_script("window.sgtool && window.sgtool.startProgress('Sending to AI')")
        rescue StandardError
        end

        UI.start_timer(0, false) do
          begin
            result = GeminiClient.generate_content(api_key, chosen_model, chosen_prompt, image_path)

            # Keep file if image processing fails; otherwise clean up.
            if result.is_a?(String) && result.include?('Unable to process input image')
              begin
                dialog.execute_script("window.sgtool && window.sgtool.setError('Unable to process input image (kept file for debug)')")
              rescue StandardError
              end
              UI.messagebox("หมายเหตุ: เก็บไฟล์ภาพไว้เพื่อดีบักที่\n#{image_path}")
            else
              File.delete(image_path) if File.exist?(image_path)
            end

            begin
              dialog.execute_script("window.sgtool && window.sgtool.stopProgress('Done')")
            rescue StandardError
            end

            if result.is_a?(String) && result.start_with?('Error:')
              if result.include?('API_KEY_INVALID')
                choice = UI.messagebox(
                  "API Key ไม่ถูกต้องหรือหมดอายุ\n\nต้องการเปิดหน้าตั้งค่าเพื่อแก้ไขตอนนี้หรือไม่?",
                  MB_YESNO,
                  'SGTool'
                )
                Settings.show_dialog if choice == IDYES
              end
              UI.messagebox(result)
            else
              self.show_result_dialog(result)
            end
          rescue => e
            begin
              dialog.execute_script("window.sgtool && window.sgtool.setError('Error: #{e.message.to_s.gsub("'", "\\'")}')")
            rescue StandardError
            end
            UI.messagebox("Error: #{e.message}")
          end
        end
      end

      dialog.show
    end
    
    def self.show_result_dialog(result)
      # Get mode for title
      mode = Settings.get_mode
      title = mode == 'generate' ? "ผลลัพธ์จาก Nano Banana AI" : "ผลลัพธ์จาก Gemini AI"
      
      # Create a simple web dialog to show the result
      begin
        dialog = UI::HtmlDialog.new(
          {
            :dialog_title => title,
            :preferences_key => "com.sarengroup.sgtool.result",
            :scrollable => true,
            :resizable => true,
            :width => 600,
            :height => 500,
            :left => 100,
            :top => 100
          }
        )
      rescue => e
        # Fallback to simple messagebox if dialog fails
        UI.messagebox(result.to_s, MB_MULTILINE, "ผลลัพธ์จาก Gemini AI")
        return
      end
      
      # Normalize result payload
      result_type = 'text'
      text = ''
      image_data_uri = nil

      if result.is_a?(Hash) && result['type'] == 'image'
        result_type = 'image'
        text = result['text'].to_s
        mime = result['mime_type'].to_s
        data = result['data'].to_s
        if !mime.empty? && !data.empty?
          image_data_uri = "data:#{mime};base64,#{data}"
        end
      else
        text = result.to_s
      end

      html = <<-HTML
        <!DOCTYPE html>
        <html>
        <head>
          <meta charset="UTF-8">
          <style>
            body { 
              font-family: 'Segoe UI', Tahoma, Geneva, Verdana, sans-serif;
              padding: 20px;
              line-height: 1.6;
              background-color: #f5f5f5;
            }
            .container {
              background-color: white;
              padding: 30px;
              border-radius: 8px;
              box-shadow: 0 2px 4px rgba(0,0,0,0.1);
            }
            h2 {
              color: #0078D7;
              border-bottom: 2px solid #0078D7;
              padding-bottom: 10px;
            }
            .content {
              white-space: pre-wrap;
              word-wrap: break-word;
            }
            .image {
              width: 100%;
              max-width: 100%;
              border-radius: 8px;
              margin-top: 10px;
              box-shadow: 0 2px 10px rgba(0,0,0,0.12);
            }
            button {
              background-color: #0078D7;
              color: white;
              border: none;
              padding: 10px 20px;
              border-radius: 4px;
              cursor: pointer;
              margin-top: 20px;
              margin-right: 8px;
            }
            button:hover {
              background-color: #005a9e;
            }
            .btn-secondary {
              background-color: #10b981;
            }
            .btn-secondary:hover {
              background-color: #059669;
            }
          </style>
        </head>
        <body>
          <div class="container">
            <h2>#{mode == 'generate' ? '🖼️' : '🎨'} #{title}</h2>
            <div id="imageBlock" style="display:none;">
              <img id="resultImage" class="image" />
              <div>
                <button class="btn-secondary" onclick="saveImage()">💾 Save Image As...</button>
              </div>
            </div>
            <div class="content" id="resultText"></div>
            <button onclick="copyToClipboard()">📋 คัดลอกข้อความ</button>
          </div>
          <script>
            var resultType = #{result_type.to_json};
            var text = #{text.to_json};
            var imageDataUri = #{image_data_uri.to_json};

            document.getElementById('resultText').textContent = text;

            if (resultType === 'image' && imageDataUri) {
              document.getElementById('imageBlock').style.display = 'block';
              document.getElementById('resultImage').src = imageDataUri;
            }

            function copyToClipboard() {
              navigator.clipboard.writeText(text).then(function() {
                alert('คัดลอกข้อความเรียบร้อย!');
              }, function(err) {
                alert('ไม่สามารถคัดลอกได้: ' + err);
              });
            }

            function saveImage() {
              if (!imageDataUri) {
                alert('ไม่มีรูปภาพให้บันทึก');
                return;
              }
              sketchup.saveGeneratedImage(imageDataUri);
            }
          </script>
        </body>
        </html>
      HTML
      
      dialog.set_html(html)

      dialog.add_action_callback('saveGeneratedImage') do |action_context, data_uri|
        begin
          data_uri = data_uri.to_s
          if !data_uri.start_with?('data:') || !data_uri.include?(';base64,')
            UI.messagebox('Error: รูปแบบข้อมูลรูปภาพไม่ถูกต้อง')
            next
          end

          header, b64 = data_uri.split(';base64,', 2)
          mime = header.sub('data:', '')
          ext = case mime
                when 'image/png' then 'png'
                when 'image/jpeg' then 'jpg'
                when 'image/webp' then 'webp'
                else 'png'
                end

          path = UI.savepanel('Save Generated Image', nil, "sgtool_generated.#{ext}")
          next unless path

          bytes = Base64.decode64(b64)
          File.binwrite(path, bytes)
          UI.messagebox("✅ บันทึกรูปภาพแล้ว: #{path}")
        rescue => e
          UI.messagebox("Error: ไม่สามารถบันทึกรูปภาพได้: #{e.message}")
        end
      end

      dialog.show
    end

    unless @loaded
      @loaded = true
      
      # 1. Menu
      parent_menu = nil
      begin
        parent_menu = UI.menu('Extensions')
      rescue StandardError
        parent_menu = nil
      end
      parent_menu = UI.menu('Plugins') unless parent_menu

      sub_menu = parent_menu.add_submenu('SGTool')
      
      # Command 1: Capture and Analyze
      cmd_capture = UI::Command.new('🎨 จับภาพและประมวลผล') {
        SGTool::Main.capture_and_analyze
      }
      cmd_capture.tooltip = "จับภาพหน้าจอและส่งไปยัง AI (วิเคราะห์/สร้างภาพ)"
      cmd_capture.status_bar_text = "จับภาพและประมวลผลด้วย AI"
      
      # Set icons (PNG for compatibility)
      icon_dir = File.join(File.dirname(__FILE__), 'icons')
      icon_small = File.join(icon_dir, 'icon16.png')
      icon_large = File.join(icon_dir, 'icon24.png')
      
      begin
        if File.exist?(icon_small) && File.exist?(icon_large)
          cmd_capture.small_icon = icon_small
          cmd_capture.large_icon = icon_large
        end
      rescue => e
        puts "SGTool: Could not load icon - #{e.message}"
      end

      sub_menu.add_item(cmd_capture)
      sub_menu.add_separator
      
      # Command 2: Settings
      cmd_settings = UI::Command.new('⚙️ Settings') {
        Settings.show_dialog
      }
      cmd_settings.tooltip = "ตั้งค่า API Key และ Model"
      cmd_settings.status_bar_text = "เปิดหน้าตั้งค่า"
      
      sub_menu.add_item(cmd_settings)

      # Command 2b: Quick API Key
      cmd_api_key = UI::Command.new('🔑 ตั้งค่า API Key') {
        Settings.prompt_api_key
      }
      cmd_api_key.tooltip = "ใส่/แก้ไข Google Gemini API Key แบบรวดเร็ว"
      cmd_api_key.status_bar_text = "ตั้งค่า API Key"

      sub_menu.add_item(cmd_api_key)
      sub_menu.add_separator
      
      # Command 3: Hello World (for testing)
      cmd_hello = UI::Command.new('Hello World') {
        SGTool::Main.hello_world
      }
      cmd_hello.tooltip = "Say Hello"
      cmd_hello.status_bar_text = "Click to see a message box"
      
      sub_menu.add_item(cmd_hello)

      # 2. Toolbar
      begin
        @toolbar = UI::Toolbar.new "SGTool"
        if File.exist?(icon_large)
          @toolbar.add_item cmd_capture
          @toolbar.restore
        end
      rescue => e
        puts "SGTool: Could not create toolbar - #{e.message}"
      end
    end
    
    # Cleanup method for safe uninstall
    def self.cleanup
      begin
        # Hide toolbar if exists
        if @toolbar
          @toolbar.hide
          @toolbar = nil
        end
      rescue => e
        puts "SGTool: Cleanup error - #{e.message}"
      end
    end

  end
end
