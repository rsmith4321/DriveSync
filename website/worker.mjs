const HOME = "backup.shootcal.com";
// The app's earlier name. Its old address keeps working and sends people to the new site.
const OLD = new Set(["drivesyncapp.com", "www.drivesyncapp.com"]);

export default {
  fetch(request, env) {
    const url = new URL(request.url);
    if (OLD.has(url.hostname) || url.protocol === "http:") {
      url.protocol = "https:";
      url.hostname = HOME;
      url.port = "";
      return Response.redirect(url, 308);
    }

    return env.ASSETS.fetch(request);
  }
};
