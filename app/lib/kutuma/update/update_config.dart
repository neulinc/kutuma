// Added by Neulinc

/// The public half of the Ed25519 update key (SPKI DER, base64). The release script signs each installer
/// with the private half, which is kept outside of the repository.
const _releaseKey = 'MCowBQYDK2VwAyEAp+yv6uEswjd1ZfdLE5IXBfMcESgWfiHy5w5JG8fmNUo=';

// For testing an update against a local server. Release builds set neither of these.
const _testFeed = String.fromEnvironment('KUTUMA_TEST_FEED');
const _testKey = String.fromEnvironment('KUTUMA_TEST_KEY');

/// The other key is only ever trusted together with the test feed.
const updatePublicKey = _testFeed == '' || _testKey == '' ? _releaseKey : _testKey;

final updateFeedUrl = Uri.parse(_testFeed == '' ? 'https://api.github.com/repos/neulinc/kutuma/releases/latest' : _testFeed);

final updateDownloadPrefix = _testFeed == '' ? 'https://github.com/neulinc/kutuma/releases/download/' : '${updateFeedUrl.origin}/download/';
