require 'sketchup.rb'
require 'json'
require 'base64'
require 'fileutils'

# Load other modules
Sketchup.require File.join(File.dirname(__FILE__), 'settings')
Sketchup.require File.join(File.dirname(__FILE__), 'gemini_client')

module SGTool
  module Main
    
    # Store toolbar reference for cleanup
    @toolbar = nil
    @history = []

    def self.ensure_dir(path)
      return nil if path.nil? || path.to_s.strip.empty?
      FileUtils.mkdir_p(path)
      path
    rescue StandardError
      nil
    end

    def self.output_base_dir
      folder = Settings.get_output_folder.to_s.strip
      return nil if folder.empty?
      normalize_path(folder)
    end

    def self.capture_dir
      base = output_base_dir
      return nil unless base
      ensure_dir(normalize_path(File.join(base, 'capture')))
    end

    def self.result_dir
      base = output_base_dir
      return nil unless base
      ensure_dir(normalize_path(File.join(base, 'result')))
    end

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
        File.delete(output_path) if !ok && File.exist?(output_path)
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
      base_capture_dir = capture_dir
      temp_dir = base_capture_dir || normalize_path(ENV['TEMP'] || ENV['TMP'] || '/tmp')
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

      history_json = begin
        JSON.generate(@history || [])
      rescue StandardError
        '[]'
      end

      html = <<-HTML
        <!DOCTYPE html>
        <html>
        <head>
          <meta charset="UTF-8" />
          <style>
            body { font-family: 'Segoe UI', Tahoma, sans-serif; margin: 0; background: #0b1220; color: #e5e7eb; }
            .wrap { display: grid; grid-template-columns: 1.3fr 1fr; gap: 14px; padding: 14px; height: calc(100vh - 28px); box-sizing: border-box; }
            .col { display: flex; flex-direction: column; gap: 14px; height: 100%; }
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
            .resultBody { padding: 12px 14px; display: flex; flex-direction: column; gap: 10px; }
            .resultText { white-space: pre-wrap; word-wrap: break-word; background: #0b1220; border: 1px solid rgba(255,255,255,0.08); border-radius: 10px; padding: 10px; min-height: 120px; font-size: 13px; }
            .resultActions { display: flex; gap: 10px; }
            .historyList { padding: 12px 14px; display: flex; flex-direction: column; gap: 8px; max-height: 200px; overflow: auto; }
            .historyItem { border: 1px solid rgba(255,255,255,0.08); border-radius: 10px; padding: 10px; background: #0b1220; cursor: pointer; }
            .historyItem:hover { border-color: rgba(59,130,246,0.8); }
            .historyMeta { font-size: 11px; opacity: 0.8; margin-bottom: 4px; }
            .historyPrompt { font-size: 12px; opacity: 0.9; }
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
            <div class="col">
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
              <div class="panel">
                <h3>Result</h3>
                <div class="resultBody">
                  <div id="resultImageBlock" style="display:none;">
                    <img id="resultImage" />
                    <div class="resultActions">
                      <button class="btnSecondary" onclick="saveImage()">💾 Save Image As...</button>
                    </div>
                  </div>
                  <div class="resultText" id="resultText"></div>
                  <div class="resultActions">
                    <button class="btnSecondary" onclick="copyResult()">📋 Copy Result</button>
                  </div>
                </div>
              </div>
              <div class="panel">
                <h3>History</h3>
                <div class="historyList" id="historyList"></div>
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
            const resultText = document.getElementById('resultText');
            const resultImageBlock = document.getElementById('resultImageBlock');
            const resultImage = document.getElementById('resultImage');
            const historyList = document.getElementById('historyList');

            const initialHistory = #{history_json};
            let history = Array.isArray(initialHistory) ? initialHistory : [];
            let currentImageDataUri = null;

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

            function setResult(payload) {
              const type = (payload && payload.type) || 'text';
              const text = (payload && payload.text) || '';
              const imageDataUri = payload && payload.imageDataUri ? payload.imageDataUri : null;
              resultText.textContent = text;
              currentImageDataUri = imageDataUri;

              if (type === 'image' && imageDataUri) {
                resultImageBlock.style.display = 'block';
                resultImage.src = imageDataUri;
              } else {
                resultImageBlock.style.display = 'none';
                resultImage.removeAttribute('src');
              }
            }

            function renderHistory() {
              if (!history.length) {
                historyList.innerHTML = '<div class="historyItem">ยังไม่มีประวัติ</div>';
                return;
              }
              historyList.innerHTML = history.map(function(h, idx) {
                const prompt = (h.prompt || '').toString();
                const shortPrompt = prompt.length > 90 ? prompt.slice(0, 90) + '…' : prompt;
                const meta = (h.time || '') + ' • ' + (h.model || '');
                return '<div class="historyItem" data-index="' + idx + '">' +
                  '<div class="historyMeta">' + meta + '</div>' +
                  '<div class="historyPrompt">' + shortPrompt + '</div>' +
                '</div>';
              }).join('');
            }

            historyList.addEventListener('click', function(evt) {
              const item = evt.target.closest('.historyItem');
              if (!item) return;
              const idx = parseInt(item.getAttribute('data-index') || '-1', 10);
              if (isNaN(idx) || idx < 0 || idx >= history.length) return;
              const h = history[idx];
              if (!h) return;
              modelEl.value = h.model || modelEl.value;
              promptEl.value = h.prompt || promptEl.value;
              updateHint();
              setResult({ type: h.result_type || 'text', text: h.result_text || '', imageDataUri: null });
            });

            renderHistory();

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

            function copyResult() {
              const text = resultText.textContent || '';
              if (!text) return;
              navigator.clipboard.writeText(text).then(function() {
                setStatus('Copied', false);
              }, function() {
                setStatus('Copy failed', false);
              });
            }

            function saveImage() {
              if (!currentImageDataUri) {
                setStatus('No image to save', false);
                return;
              }
              if (window.sketchup && sketchup.saveGeneratedImage) {
                sketchup.saveGeneratedImage(currentImageDataUri);
              }
            }

            // Called by Ruby
            window.sgtool = {
              startProgress: function(text) { startProgress(text || 'Sending to AI'); },
              stopProgress: function(text) { stopProgress(text || 'Done'); },
              setError: function(text) {
                stopProgress();
                status.textContent = text || 'Error';
              },
              setResult: function(payload) {
                stopProgress('Done');
                setResult(payload || {});
              },
              addHistory: function(entry) {
                if (!entry) return;
                history.unshift(entry);
                if (history.length > 20) history = history.slice(0, 20);
                renderHistory();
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

      dialog.add_action_callback('saveGeneratedImage') do |_ctx, data_uri|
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

          default_dir = nil
          begin
            base_dir = output_base_dir
            default_dir = normalize_path(File.join(base_dir, 'result')) if base_dir
          rescue StandardError
          end
          path = UI.savepanel('Save Generated Image', default_dir, "sgtool_generated.#{ext}")
          next unless path

          bytes = Base64.decode64(b64)
          File.binwrite(path, bytes)
          UI.messagebox("✅ บันทึกรูปภาพแล้ว: #{path}")
        rescue => e
          UI.messagebox("Error: ไม่สามารถบันทึกรูปภาพได้: #{e.message}")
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
          retry_count = 0
          retry_paths = []
          current_path = image_path

          begin
            result = GeminiClient.generate_content(api_key, chosen_model, chosen_prompt, current_path)

            # Auto-retry if image processing fails
            if result.is_a?(String) && result.include?('Unable to process input image') && retry_count < 2
              retry_count += 1

              if retry_count == 1
                # First retry: re-encode with ImageRep
                begin
                  dialog.execute_script("window.sgtool && window.sgtool.startProgress('Retrying: Re-encoding image')")
                rescue StandardError
                end

                ext = File.extname(current_path).downcase
                new_ext = (ext == '.png') ? '.jpg' : '.png'
                base = File.basename(current_path, '.*')
                dir = File.dirname(current_path)
                retry_path = normalize_path(File.join(dir, "#{base}_reenc#{new_ext}"))

                if self.try_reencode_image(current_path, retry_path)
                  retry_paths << retry_path
                  current_path = retry_path
                  result = GeminiClient.generate_content(api_key, chosen_model, chosen_prompt, current_path)
                end
              elsif retry_count == 2
                # Second retry: recapture with smaller size
                begin
                  dialog.execute_script("window.sgtool && window.sgtool.startProgress('Retrying: Smaller capture')")
                rescue StandardError
                end

                view = Sketchup.active_model.active_view
                if view
                  mode = Settings.get_mode
                  retry_w = (mode == 'generate') ? 640 : 1024
                  retry_h = (mode == 'generate') ? 480 : 768

                  ext = File.extname(current_path).downcase
                  new_ext = (ext == '.png') ? '.jpg' : '.png'
                  base = File.basename(current_path, '.*')
                  dir = File.dirname(current_path)
                  retry_path = normalize_path(File.join(dir, "#{base}_small#{new_ext}"))

                  compression = (new_ext == '.jpg') ? 0.80 : nil
                  if self.try_write_image(view, retry_path, retry_w, retry_h, true, compression)
                    retry_paths << retry_path
                    current_path = retry_path
                    result = GeminiClient.generate_content(api_key, chosen_model, chosen_prompt, current_path)
                  end
                end
              end
            end

            # Clean up retry temp files
            retry_paths.each do |p|
              File.delete(p) if File.exist?(p)
            rescue StandardError
            end

            # Keep original file if image processing fails; otherwise clean up (unless user chose output folder).
            keep_capture = false
            begin
              base_dir = output_base_dir
              if base_dir
                keep_capture = normalize_path(image_path).start_with?(normalize_path(File.join(base_dir, 'capture')))
              end
            rescue StandardError
            end

            if result.is_a?(String) && result.include?('Unable to process input image')
              begin
                dialog.execute_script("window.sgtool && window.sgtool.setError('Unable to process input image (kept file for debug)')")
              rescue StandardError
              end
              UI.messagebox("หมายเหตุ: เก็บไฟล์ภาพไว้เพื่อดีบักที่\n#{image_path}\n\nลองเปลี่ยน Model เป็น 'gemini-2.5-flash-image' หรือปรับ prompt อีกครั้ง")
            else
              File.delete(image_path) if File.exist?(image_path) && !keep_capture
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

              saved_result_path = nil
              if result_type == 'image' && !data.to_s.empty?
                begin
                  dir = result_dir
                  if dir
                    ext = case mime
                          when 'image/png' then 'png'
                          when 'image/jpeg' then 'jpg'
                          when 'image/webp' then 'webp'
                          else 'png'
                          end
                    base = File.basename(image_path.to_s, '.*')
                    stamp = Time.now.strftime('%Y%m%d_%H%M%S')
                    saved_result_path = normalize_path(File.join(dir, "#{base}_result_#{stamp}.#{ext}"))
                    File.binwrite(saved_result_path, Base64.decode64(data))
                  end
                rescue StandardError => e
                  puts "SGTool: Could not save result image - #{e.class}: #{e.message}"
                end
              end

              payload = {
                'type' => result_type,
                'text' => text,
                'imageDataUri' => image_data_uri
              }

              entry = {
                'time' => Time.now.strftime('%Y-%m-%d %H:%M:%S'),
                'model' => chosen_model,
                'prompt' => chosen_prompt,
                'result_type' => result_type,
                'result_text' => text,
                'result_path' => saved_result_path
              }

              @history ||= []
              @history.unshift(entry)
              @history = @history.first(20)

              begin
                dialog.execute_script("window.sgtool && window.sgtool.setResult(#{payload.to_json})")
                dialog.execute_script("window.sgtool && window.sgtool.addHistory(#{entry.to_json})")
              rescue StandardError
              end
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
