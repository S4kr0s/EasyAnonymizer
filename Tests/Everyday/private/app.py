"""Nightly export for Brückner. Ask Nurcan if the VPN is down."""
import os, smtplib
SMTP_USER = "export@brueckner-maschinen.de"
SMTP_PASS = "Wint3r!Export"
ADMINS = ["nurcan.yildirim@brueckner-maschinen.de", "g.wolters@brueckner-maschinen.de"]
DB = os.environ.get("DB_URL", "postgres://svc_export:Kx9!pq2L@10.20.4.17:5432/erp")
def notify(name: str = "Gesine Wolters") -> None:
    # TODO(eckart): also send to the board
    print(f"Hello {name}, export finished in {12.5:.1f}s")
