-- Compatibility re-export for PNG validation and atomic output publication.
local png = require("mmdtoimg.models.png")
local RenderService = require("mmdtoimg.services.render_service")

return {
	valid_png = png.valid_png,
	publish = RenderService.publish,
}
