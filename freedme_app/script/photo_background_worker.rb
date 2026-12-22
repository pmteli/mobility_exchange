# One bounded image at a time, isolated from web/SMS processing.
running = true
Signal.trap('TERM') { running = false }
Signal.trap('INT') { running = false }
while running
  EquipmentMedia::BackgroundRemoval.run_one!
  sleep 3 if running
end
