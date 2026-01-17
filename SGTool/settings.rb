require 'json'

module SGTool
  module Settings
    
    DEFAULTS = {
      'api_key' => '',
      'model_name' => 'gemini-1.5-flash',
      'prompt' => 'Describe this architectural view in detail for a client presentation. Focus on style, materials, and atmosphere.',
      'mode' => 'analyze',
      'output_folder' => ''
    }
    
    # Available models
    MODELS = {
      'Gemini (Analyze)' => [
        'gemini-1.5-flash',
        'gemini-1.5-pro',
        'gemini-2.0-flash-exp'
      ],
      'Nano Banana (Image-to-Image)' => [
        'gemini-2.5-flash-image',
        'gemini-3-pro-image-preview'
      ]
    }

    def self.load_settings
      settings = {}
      DEFAULTS.keys.each do |key|
        settings[key] = Sketchup.read_default('SGTool', key, DEFAULTS[key])
      end
      settings
    end

    def self.save_settings(settings)
      settings.each do |key, value|
        Sketchup.write_default('SGTool', key, value)
      end
    end

    def self.show_dialog
      settings = self.load_settings
      
      # Create HTML Dialog
      begin
        dialog = UI::HtmlDialog.new(
          {
            :dialog_title => "SGTool Settings",
            :preferences_key => "com.sarengroup.sgtool.settings",
            :scrollable => true,
            :resizable => true,
            :width => 600,
            :height => 500,
            :min_width => 500,
            :min_height => 400,
            :left => 100,
            :top => 100,
            :style => UI::HtmlDialog::STYLE_DIALOG
          }
        )
      rescue => e
        # Fallback to simple inputbox if dialog fails
        puts "SGTool: Could not create settings dialog - #{e.message}"
        self.show_simple_settings
        return
      end
      
      # HTML content
      html = <<-HTML
        <!DOCTYPE html>
        <html>
        <head>
          <meta charset="UTF-8">
          <style>
            * {
              margin: 0;
              padding: 0;
              box-sizing: border-box;
            }
            body { 
              font-family: 'Segoe UI', Tahoma, Geneva, Verdana, sans-serif;
              padding: 30px;
              background: linear-gradient(135deg, #667eea 0%, #764ba2 100%);
              min-height: 100vh;
            }
            .container {
              background-color: white;
              padding: 30px;
              border-radius: 12px;
              box-shadow: 0 10px 30px rgba(0,0,0,0.3);
            }
            h2 {
              color: #333;
              margin-bottom: 25px;
              font-size: 24px;
              border-bottom: 3px solid #667eea;
              padding-bottom: 10px;
            }
            .form-group {
              margin-bottom: 20px;
            }
            label {
              display: block;
              margin-bottom: 8px;
              color: #555;
              font-weight: 600;
              font-size: 14px;
            }
            input, textarea, select {
              width: 100%;
              padding: 12px;
              border: 2px solid #e0e0e0;
              border-radius: 6px;
              font-size: 14px;
              font-family: 'Segoe UI', sans-serif;
              transition: border-color 0.3s;
              background-color: white;
            }
            input:focus, textarea:focus, select:focus {
              outline: none;
              border-color: #667eea;
            }
            textarea {
              min-height: 100px;
              resize: vertical;
            }
            .button-group {
              display: flex;
              gap: 10px;
              margin-top: 25px;
            }
            button {
              flex: 1;
              padding: 12px 24px;
              border: none;
              border-radius: 6px;
              font-size: 14px;
              font-weight: 600;
              cursor: pointer;
              transition: all 0.3s;
            }
            .btn-save {
              background: linear-gradient(135deg, #667eea 0%, #764ba2 100%);
              color: white;
            }
            .btn-save:hover {
              transform: translateY(-2px);
              box-shadow: 0 5px 15px rgba(102, 126, 234, 0.4);
            }
            .btn-cancel {
              background-color: #f0f0f0;
              color: #666;
            }
            .btn-cancel:hover {
              background-color: #e0e0e0;
            }
            .btn-test {
              background-color: #10b981;
              color: white;
            }
            .btn-test:hover {
              background-color: #059669;
              transform: translateY(-1px);
              box-shadow: 0 5px 15px rgba(16, 185, 129, 0.3);
            }
            .hint {
              font-size: 12px;
              color: #888;
              margin-top: 5px;
            }
            .api-link {
              color: #667eea;
              text-decoration: none;
            }
            .api-link:hover {
              text-decoration: underline;
            }
          </style>
        </head>
        <body>
          <div class="container">
            <h2>⚙️ SGTool Settings</h2>
            <form id="settingsForm">
              <div class="form-group">
                <label for="apiKey">🔑 Google Gemini API Key:</label>
                <input type="text" id="apiKey" name="apiKey" value="#{settings['api_key']}" placeholder="AIza...">
                <div class="hint">
                  Get your free API key from <a href="https://makersuite.google.com/app/apikey" class="api-link" target="_blank">Google AI Studio</a>
                </div>
              </div>
              
              <div class="form-group">
                <label for="modelName">🤖 Model Name:</label>
                <select id="modelName" name="modelName">
                  <optgroup label="Gemini (Analyze Images)">
                    <option value="gemini-1.5-flash" #{settings['model_name'] == 'gemini-1.5-flash' ? 'selected' : ''}>gemini-1.5-flash (fast & free)</option>
                    <option value="gemini-1.5-pro" #{settings['model_name'] == 'gemini-1.5-pro' ? 'selected' : ''}>gemini-1.5-pro (detailed)</option>
                    <option value="gemini-2.0-flash-exp" #{settings['model_name'] == 'gemini-2.0-flash-exp' ? 'selected' : ''}>gemini-2.0-flash-exp (newest)</option>
                  </optgroup>
                  <optgroup label="Nano Banana (Image-to-Image)">
                    <option value="gemini-2.5-flash-image" #{settings['model_name'] == 'gemini-2.5-flash-image' ? 'selected' : ''}>gemini-2.5-flash-image (fast image edit)</option>
                    <option value="gemini-3-pro-image-preview" #{settings['model_name'] == 'gemini-3-pro-image-preview' ? 'selected' : ''}>gemini-3-pro-image-preview (pro image edit)</option>
                  </optgroup>
                </select>
                <div class="hint">Choose model for image analysis or generation</div>
              </div>
              
              <div class="form-group">
                <label for="prompt">💬 Prompt:</label>
                <textarea id="prompt" name="prompt" placeholder="Enter your prompt...">#{settings['prompt']}</textarea>
                <div class="hint" id="promptHint">For Gemini: Describe what to analyze. For Nano Banana: Describe image to generate</div>
              </div>

              <div class="form-group">
                <label for="outputFolder">📁 Output Folder (capture/result):</label>
                <div style="display:flex; gap:8px;">
                  <input type="text" id="outputFolder" name="outputFolder" value="#{settings['output_folder']}" placeholder="C:\\path\\to\\folder">
                  <button type="button" class="btn-test" style="flex:0 0 auto;" onclick="chooseFolder()">เลือกโฟลเดอร์</button>
                </div>
                <div class="hint">ระบบจะสร้างโฟลเดอร์ย่อย capture และ result อัตโนมัติ</div>
              </div>
              
              <div class="button-group">
                <button type="button" class="btn-test" onclick="testApiKey()">🧪 Test API Key</button>
                <button type="submit" class="btn-save">💾 Save Settings</button>
                <button type="button" class="btn-cancel" onclick="cancelSettings()">❌ Cancel</button>
              </div>
            </form>
          </div>
          
          <script>
            // Update prompt hint based on selected model
            document.getElementById('modelName').addEventListener('change', function() {
              var hint = document.getElementById('promptHint');
              var prompt = document.getElementById('prompt');
              
              if (this.value.includes('-image') || this.value.includes('image-preview')) {
                hint.textContent = 'Nano Banana (Image-to-Image): อธิบายสิ่งที่อยากให้ AI ปรับ/สร้างจากภาพ screenshot (เช่น เปลี่ยนสไตล์ แสง วัสดุ)';
                if (prompt.value.includes('Describe this architectural')) {
                  prompt.value = 'Using the provided screenshot, turn this into a photorealistic architectural rendering. Keep the same camera angle and composition. Improve lighting and materials.';
                }
              } else {
                hint.textContent = 'Gemini: Describe what aspects to analyze in the screenshot';
                if (prompt.value.includes('Generate a photorealistic')) {
                  prompt.value = 'Describe this architectural view in detail for a client presentation. Focus on style, materials, and atmosphere.';
                }
              }
            });
            
            document.getElementById('settingsForm').addEventListener('submit', function(e) {
              e.preventDefault();
              
              var apiKey = document.getElementById('apiKey').value;
              var modelName = document.getElementById('modelName').value;
              var prompt = document.getElementById('prompt').value;
              var outputFolder = document.getElementById('outputFolder').value;
              
              if (!apiKey.trim()) {
                alert('กรุณาใส่ API Key');
                return;
              }
              
              if (!modelName.trim()) {
                alert('กรุณาใส่ Model Name');
                return;
              }
              
              if (!prompt.trim()) {
                alert('กรุณาใส่ Prompt');
                return;
              }
              
              // Send data to SketchUp
              sketchup.saveSettings(apiKey, modelName, prompt, outputFolder);
            });

            function testApiKey() {
              var apiKey = document.getElementById('apiKey').value;
              var modelName = document.getElementById('modelName').value;

              if (!apiKey.trim()) {
                alert('กรุณาใส่ API Key');
                return;
              }

              // Ask Ruby side to validate the key (and selected model)
              sketchup.testApiKey(apiKey, modelName);
            }
            
            function cancelSettings() {
              sketchup.closeDialog();
            }

            function chooseFolder() {
              if (window.sketchup && sketchup.selectFolder) {
                sketchup.selectFolder('');
              }
            }
          </script>
        </body>
        </html>
      HTML
      
      dialog.set_html(html)
      
      # Add callback for save
      dialog.add_action_callback("saveSettings") do |action_context, api_key, model_name, prompt, output_folder|
        new_settings = {
          'api_key' => api_key,
          'model_name' => model_name,
          'prompt' => prompt,
          'output_folder' => output_folder
        }
        self.save_settings(new_settings)
        UI.messagebox("✅ บันทึกการตั้งค่าเรียบร้อย")
        dialog.close
      end

      dialog.add_action_callback("selectFolder") do |action_context, _|
        begin
          folder = UI.select_directory(title: 'Select Output Folder')
          if folder && !folder.to_s.strip.empty?
            dialog.execute_script("document.getElementById('outputFolder').value = #{folder.to_json}")
          end
        rescue => e
          UI.messagebox("Error: ไม่สามารถเลือกโฟลเดอร์ได้: #{e.message}")
        end
      end

      dialog.add_action_callback("testApiKey") do |action_context, api_key, model_name|
        begin
          if defined?(SGTool::GeminiClient) && SGTool::GeminiClient.respond_to?(:test_api_key)
            result = SGTool::GeminiClient.test_api_key(api_key, model_name)
            UI.messagebox(result)
          else
            UI.messagebox("Error: GeminiClient ยังไม่พร้อมใช้งาน")
          end
        rescue => e
          UI.messagebox("Error: ไม่สามารถทดสอบ API Key ได้: #{e.message}")
        end
      end
      
      # Add callback for close
      dialog.add_action_callback("closeDialog") do |action_context|
        dialog.close
      end
      
      dialog.show
    end
    
    # Fallback simple settings dialog
    def self.show_simple_settings
      settings = self.load_settings
      
      prompts = ["API Key", "Model Name", "Prompt", "Output Folder"]
      defaults = [settings['api_key'], settings['model_name'], settings['prompt'], settings['output_folder']]
      
      results = UI.inputbox(prompts, defaults, "SGTool Settings")
      
      if results
        new_settings = {
          'api_key' => results[0],
          'model_name' => results[1],
          'prompt' => results[2],
          'output_folder' => results[3]
        }
        self.save_settings(new_settings)
        UI.messagebox("✅ บันทึกการตั้งค่าเรียบร้อย")
      end
    end

    # Quick prompt to set/update only the API key.
    # Useful when the user hits an invalid-key error during analysis.
    def self.prompt_api_key
      current_key = get_api_key
      results = UI.inputbox([
        "Google Gemini API Key"
      ], [
        current_key
      ], "SGTool - ตั้งค่า API Key")

      return false unless results

      api_key = results[0].to_s.strip
      if api_key.empty?
        UI.messagebox("API Key ว่างเปล่า - ไม่ได้บันทึก")
        return false
      end

      self.save_settings({ 'api_key' => api_key })
      UI.messagebox("✅ บันทึก API Key เรียบร้อย")
      true
    end

    def self.get_api_key
      Sketchup.read_default('SGTool', 'api_key', '')
    end

    def self.get_model_name
      Sketchup.read_default('SGTool', 'model_name', 'gemini-1.5-flash')
    end

    def self.get_prompt
      Sketchup.read_default('SGTool', 'prompt', DEFAULTS['prompt'])
    end

    def self.get_output_folder
      Sketchup.read_default('SGTool', 'output_folder', '')
    end
    
    def self.get_mode
      model = get_model_name
      return 'generate' if model.to_s.include?('-image') || model.to_s.include?('image-preview')
      'analyze'
    end

  end
end
