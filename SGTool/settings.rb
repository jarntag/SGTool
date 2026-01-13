module SGTool
  module Settings
    
    DEFAULTS = {
      'api_key' => '',
      'model_name' => 'gemini-1.5-flash',
      'prompt' => 'Describe this architectural view in detail for a client presentation. Focus on style, materials, and atmosphere.'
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
      
      prompts = ["API Key", "Model Name", "Prompt"]
      defaults = [settings['api_key'], settings['model_name'], settings['prompt']]
      
      # Using a larger input box for prompt might be tricky with UI.inputbox as they are single line.
      # For now, we stick to standard inputbox.
      results = UI.inputbox(prompts, defaults, "SGTool Settings")
      
      if results
        new_settings = {
          'api_key' => results[0],
          'model_name' => results[1],
          'prompt' => results[2]
        }
        self.save_settings(new_settings)
        return true
      end
      return false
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

  end
end
