(function () {
  var form = document.getElementById('delete-form');
  var statusEl = document.getElementById('form-status');
  var copyEmailBtn = document.getElementById('copy-email');
  var copyTemplateBtn = document.getElementById('copy-template');

  function buildBody(username, email, notes) {
    return [
      'Please permanently delete my Flexiyo account and associated personal data.',
      '',
      'Username / Handle: ' + username,
      'Registered email: ' + email,
      notes ? 'Note: ' + notes : '',
      '',
      'I confirm that I understand account deletion becomes permanent after the 30-day grace period.'
    ].filter(Boolean).join('\n');
  }

  function showStatus(message) {
    if (!statusEl) return;
    statusEl.textContent = message;
    statusEl.classList.add('visible');
  }

  function copyText(text, btn, idleLabel) {
    if (!navigator.clipboard || !navigator.clipboard.writeText) {
      showStatus('Copy is unavailable in this browser. Email support@flexiyo.kkrx.dev directly.');
      return;
    }
    navigator.clipboard.writeText(text).then(function () {
      if (!btn) return;
      btn.textContent = 'Copied';
      setTimeout(function () {
        btn.textContent = idleLabel;
      }, 2000);
    }).catch(function () {
      showStatus('Could not copy automatically. Email support@flexiyo.kkrx.dev directly.');
    });
  }

  if (form) {
    form.addEventListener('submit', function (event) {
      event.preventDefault();
      var username = document.getElementById('username').value.trim();
      var email = document.getElementById('email').value.trim();
      var notes = document.getElementById('notes').value.trim();
      var subject = 'Account Deletion Request - ' + username;
      var body = buildBody(username, email, notes);
      var mailtoUrl = 'mailto:support@flexiyo.kkrx.dev?subject=' +
        encodeURIComponent(subject) +
        '&body=' + encodeURIComponent(body);
      window.location.href = mailtoUrl;
      showStatus('Opening your email app with a pre-filled deletion request. If nothing opened, use "Copy request text" below and send it to support@flexiyo.kkrx.dev.');
    });
  }

  if (copyEmailBtn) {
    copyEmailBtn.addEventListener('click', function () {
      copyText('support@flexiyo.kkrx.dev', copyEmailBtn, 'Copy email');
    });
  }

  if (copyTemplateBtn) {
    copyTemplateBtn.addEventListener('click', function () {
      var username = (document.getElementById('username').value || '').trim() || '@yourhandle';
      var email = (document.getElementById('email').value || '').trim() || 'you@example.com';
      var notes = (document.getElementById('notes').value || '').trim();
      var text = 'To: support@flexiyo.kkrx.dev\n' +
        'Subject: Account Deletion Request - ' + username + '\n\n' +
        buildBody(username, email, notes);
      copyText(text, copyTemplateBtn, 'Copy request text');
    });
  }
})();
