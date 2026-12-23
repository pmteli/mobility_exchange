"""Host watchdog for NFR007. Never include application logs in mail."""
import os, smtplib, ssl, subprocess, sys, time
from email.message import EmailMessage
from pathlib import Path

state = Path('/var/lib/freedme-alert/incident')
recipient = os.environ['ALERT_TO']


def health():
    def props(unit):
        output = subprocess.check_output(['systemctl', 'show', 'freedme-dr.' + unit,
            '-p', 'ActiveState,Result,ExecMainExitTimestampMonotonic,ExecMainStartTimestampMonotonic'],
            text=True, timeout=10)
        return dict(line.split('=', 1) for line in output.splitlines())

    if props('timer')['ActiveState'] != 'active':
        return 'Backup timer is inactive.'
    job = props('service')
    if job['ActiveState'] == 'failed' or job['Result'] != 'success':
        return 'Backup sync failed. Check S3 access, disk space and database backup age.'
    running = job['ActiveState'] == 'activating'
    stamp = int(job['ExecMainStartTimestampMonotonic' if running else 'ExecMainExitTimestampMonotonic'])
    if time.monotonic() - stamp / 1e6 > (900 if running else 2100):
        return 'Backup sync is overdue or stalled.'
    return None if running or not stamp else ''


def mail(status, detail):
    env = {}
    for line in Path('/home/ubuntu/freedme-production/.env.integrations').read_text().splitlines():
        k, _, v = line.partition('=')
        if k in ('SES_SMTP_USERNAME', 'SES_SMTP_PASSWORD'):
            env[k] = v.strip().strip('"').strip("'")
    msg = EmailMessage()
    msg['From'] = 'FreeDME <info@mobilityexchange.org>'
    msg['To'] = recipient
    msg['Subject'] = f'[FreeDME production] Backup {status}'
    msg.set_content(detail + '\n\nHost: freedme-production\nCheck: sudo journalctl -u freedme-dr.service -n 30')
    with smtplib.SMTP('email-smtp.us-west-2.amazonaws.com', 587, timeout=20) as smtp:
        smtp.starttls(context=ssl.create_default_context())
        smtp.login(env['SES_SMTP_USERNAME'], env['SES_SMTP_PASSWORD'])
        smtp.send_message(msg)
    print('SES accepted', status)


def check():
    try:
        issue = health()
    except Exception:
        issue = 'The watchdog could not read backup status.'
    if issue is None:
        return
    if issue:
        if not state.exists() or time.time() - state.stat().st_mtime >= 21600:
            mail('ALERT', issue)
            state.touch()
    elif state.exists():
        mail('recovered', 'The timer is active and the latest backup sync succeeded.')
        state.unlink()


if __name__ == '__main__':
    if sys.argv[1:] == ['test']:
        mail('TEST', 'Delivery test only. No backup failure was triggered.')
    else:
        check()
