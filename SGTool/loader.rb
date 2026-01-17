require 'sketchup.rb'

module SGTool
  begin
    puts "SGTool: loader.rb starting from #{__FILE__}"

    # Load core modules with explicit paths so failures are visible.
    Sketchup.require File.join(File.dirname(__FILE__), 'settings')
    Sketchup.require File.join(File.dirname(__FILE__), 'gemini_client')
    Sketchup.require File.join(File.dirname(__FILE__), 'main')

    puts "SGTool: loader.rb finished successfully"
  rescue => e
    begin
      puts "SGTool: Load failed - #{e.class}: #{e.message}"
      puts e.backtrace.join("\n")
    rescue StandardError
    end

    begin
      UI.messagebox("SGTool โหลดไม่สำเร็จ:\n#{e.class}: #{e.message}\n\nเปิด Ruby Console เพื่อดูรายละเอียด")
    rescue StandardError
    end
  end
end
