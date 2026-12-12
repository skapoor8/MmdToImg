-- Compatibility re-export for PNG validation and atomic output publication.
local png = require("mmdtoimg.utils.png")
local outputs = require("mmdtoimg.utils.outputs")

return {
	valid_png = png.valid_png,
	publish = outputs.publish,
}
