-- Runs when the mod is mounted: load the GE extension and keep it loaded
-- across level changes.
load('earthTimeTrial')
setExtensionUnloadMode('earthTimeTrial', 'manual')
