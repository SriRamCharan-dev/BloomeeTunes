import 'package:Bloomee/core/adapters/track_adapter.dart';
import 'package:Bloomee/core/models/exported.dart';
import 'package:Bloomee/utils/artwork_url.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('upgradeArtworkUrl upgrades JioSaavn, YT Music, Spotify, Apple, Deezer, SoundCloud', () {
    expect(
      upgradeArtworkUrl('https://c.saavncdn.com/123/Kadali-Chera-150x150.jpg'),
      'https://c.saavncdn.com/123/Kadali-Chera-500x500.jpg',
    );
    expect(
      upgradeArtworkUrl('https://c.saavncdn.com/123/Kadali-Chera_50x50.jpg'),
      'https://c.saavncdn.com/123/Kadali-Chera_500x500.jpg',
    );
    expect(
      upgradeArtworkUrl('https://c.saavncdn.com/123/Cover-1000x1000.jpg'),
      'https://c.saavncdn.com/123/Cover-1000x1000.jpg',
    );
    expect(
      upgradeArtworkUrl('https://lh3.googleusercontent.com/abc=w120-h120-l90-rj'),
      'https://lh3.googleusercontent.com/abc=w1200-h1200-l90-rj',
    );
    expect(
      upgradeArtworkUrl('https://yt3.ggpht.com/xyz=s120-c-k-c0x00ffffff-no-rj'),
      'https://yt3.ggpht.com/xyz=s1200-c-k-c0x00ffffff-no-rj',
    );
    expect(
      upgradeArtworkUrl('https://i.scdn.co/image/ab67616d00001e02abcd1234'),
      'https://i.scdn.co/image/ab67616d0000b273abcd1234',
    );
    expect(
      upgradeArtworkUrl('https://is1-ssl.mzstatic.com/image/thumb/x/100x100bb.jpg'),
      'https://is1-ssl.mzstatic.com/image/thumb/x/1200x1200bb.jpg',
    );
    expect(
      upgradeArtworkUrl('https://e-cdns-images.dzcdn.net/images/cover/abc/250x250-000000.jpg'),
      'https://e-cdns-images.dzcdn.net/images/cover/abc/1000x1000-000000.jpg',
    );
    expect(
      upgradeArtworkUrl('https://i1.sndcdn.com/artworks-abc-large.jpg'),
      'https://i1.sndcdn.com/artworks-abc-t500x500.jpg',
    );
  });

  test('YouTube ytimg only upgrades speculatively when allowed', () {
    const yt = 'https://i.ytimg.com/vi/dQw4w9WgXcQ/hqdefault.jpg';
    expect(
      upgradeArtworkUrl(yt, allowSpeculativeYouTube: true),
      'https://i.ytimg.com/vi/dQw4w9WgXcQ/maxresdefault.jpg',
    );
    expect(upgradeArtworkUrl(yt, allowSpeculativeYouTube: false), yt);
    expect(upgradeArtworkUrl('file:///data/user/0/art.jpg'), 'file:///data/user/0/art.jpg');
  });

  test('trackToMediaItem sets HD artUri and mediaItemToTrack preserves urlHigh', () {
    const track = Track(
      id: 't1',
      title: 'Kadali Chera',
      artists: [ArtistSummary(id: 'a1', name: 'Dhibu Ninan Thomas')],
      thumbnail: Artwork(
        url: 'https://c.saavncdn.com/123/Kadali-Chera-150x150.jpg',
        urlLow: 'https://c.saavncdn.com/123/Kadali-Chera-50x50.jpg',
        urlHigh: 'https://c.saavncdn.com/123/Kadali-Chera-150x150.jpg',
        layout: ImageLayout.square,
      ),
      isExplicit: false,
    );

    final mi = trackToMediaItem(track);
    expect(
      mi.artUri.toString(),
      'https://c.saavncdn.com/123/Kadali-Chera-500x500.jpg',
    );

    final roundTrip = mediaItemToTrack(mi);
    expect(
      roundTrip.thumbnail.urlHigh,
      'https://c.saavncdn.com/123/Kadali-Chera-500x500.jpg',
    );
    expect(
      roundTrip.thumbnail.urlLow,
      'https://c.saavncdn.com/123/Kadali-Chera-50x50.jpg',
    );
  });
}
