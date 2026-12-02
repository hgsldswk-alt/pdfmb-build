'''Render the two App Store profile mappings from the template.'''
import os
from pathlib import Path
import plistlib
import sys

data = plistlib.loads(Path(__file__).with_name('ExportOptions.plist').read_bytes())
data['teamID'] = os.environ['TEAM_ID']
app = os.environ.get('APP_ID', 'com.hgsldswk.pdfmb')
data['provisioningProfiles'] = {
    app: os.environ.get('APP_PROFILE', 'PDFMB AppStore'),
    app + '.share': os.environ.get('SHARE_PROFILE', 'PDFMB Share AppStore'),
}
sys.stdout.buffer.write(plistlib.dumps(data))
