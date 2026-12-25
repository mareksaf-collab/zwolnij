[out:json][timeout:35][maxsize:67108864];
area["ISO3166-1"="CZ"]["admin_level"="2"]->.a;
rel(area.a)["type"="enforcement"]["enforcement"="average_speed"]->.r;
.r out meta geom;
way(r.r:"section");
out body;
