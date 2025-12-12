module SGTool
  module Main
    
    def self.hello_world
      UI.messagebox("Hello World from SGTool!")
    end

    def self.create_ui
      unless file_loaded?(__FILE__)
        # 1. Menu
        menu = UI.menu('Plugins')
        sub_menu = menu.add_submenu('SGTool')
        
        cmd = UI::Command.new('Hello World') {
          self.hello_world
        }
        cmd.tooltip = "Say Hello"
        cmd.status_bar_text = "Click to see a message box"
        
        # Icon path
        icon_path = File.join(File.dirname(__FILE__), 'icons', 'logo.svg')
        cmd.small_icon = icon_path
        cmd.large_icon = icon_path
        cmd.vector_icon = icon_path # SketchUp 2016+ supports vector icons

        sub_menu.add_item(cmd)

        # 2. Toolbar
        toolbar = UI::Toolbar.new "SGTool"
        toolbar.add_item cmd
        toolbar.restore

        file_loaded(__FILE__)
      end
    end

    # Initialize UI
    self.create_ui

  end
end
