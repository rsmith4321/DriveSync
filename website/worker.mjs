export default {
  fetch(request, env) {
    const url = new URL(request.url);
    if (url.hostname === "www.drivesyncapp.com" || url.protocol === "http:") {
      url.protocol = "https:";
      url.hostname = "drivesyncapp.com";
      url.port = "";
      return Response.redirect(url, 308);
    }

    return env.ASSETS.fetch(request);
  }
};
