/**
	pntest -- the offline harness.

	It drives **the real code that ships**: `PatternPlugin` through its
	parameter list, its `SetTime`, `SetBeatInfo`, the Audio buffer parameter
	and its `Advance`, which is exactly what `ProcessOpenGL` calls. Nothing
	below is a re-transcription of the tracker.

	    --timing    the cursor is on row floor( t / T ) mod Rows at every frame
	                of a ten-minute run, from a host clock at 499 million ms
	    --onset     a burst in band k writes one note, in channel k, on the row
	                current at that frame, and nowhere else
	    --prime     loud audio already playing when the clip starts writes no
	                false note in the first second
	    --pitch     a peak at bin j becomes the note the bin law predicts, under
	                both laws, folded and unfolded
	    --ring      the next pass overwrites; a row with no onset is cleared,
	                or kept with Keep Notes on
	    --detected  a metronome at 120 (and 100, 150) BPM is detected within
	                +-1 BPM inside six seconds
	    --groove    drum grooves rendered as AUDIO through the FFT -- backbeat,
	                kick-heavy, syncopated kick, syncopated pluck across 80..170
	                BPM, the release video's house groove at 115..135 -- are
	                detected within +-1 BPM at the right metrical level inside
	                six seconds; v0.1.0's detector must fail the same set
	    --tempo-wav f.wav --truth N [--from S] [--fps N] [--legacy]
	                the detected tempo of a real file, once a second
	    --send      Tempo Out's policy against a fake Resolume: one send per
	                tempo, resends capped when Resolume does not take it, no
	                fight with an operator, When Lost, one sender per process
	                and the job going to whoever has a tempo, the lost state,
	                the status row's HOLD, no revival after a silence; no
	                hysteresis, and each v0.2.0 rule v0.2.1 replaced, must fail
	    --follow    Tempo Out following a change of music (a cut, a gap, a
	                crossfade between rendered grooves): a cut sent within 5 s
	                as one message, nothing in between; v0.2.0's confirmation
	                must fail
	    --osc       Tempo Out's datagram through a real socket on 127.0.0.1
	                (never port 7000), byte for byte; the plain-float form
	                Resolume clamps to 500 must fail
	    --names     no parameter name over FFGL's 16 characters, none duplicated
	                as written or as Resolume addresses it; every id answers
	                GetParameterDisplay with no host (the BPM slider in BPM)
	    --font      the glyph table has every character the screen draws
	    --list      the fleet's parameter listing, for tools/sweep.py
	    --grid      every glyph lands on the whole-pixel grid at every Scale,
	                at 640x360 and 320x180 (the one check that reads pixels);
	                Hide Screen leaves every pixel transparent black
	    --bench     ms/frame at 720p, 1080p and 4K
	    --redraw    every instant drawn three times at one host time (Resolume's
	                preview, output and thumbnails) leaves every cell, row,
	                meter and tempo exactly where one draw does; a clock stopped
	                for more than eight draws counts again
	    --hostclock the clock as Resolume drives it -- milliseconds at 499
	                million, the unit measured, not forced: no step across the
	                real clock and the host's, row 0 where the clip started, no
	                false note from loud audio at the start, no early tempo
	    --diag      the constructor takes microseconds and touches no disk;
	                the log folder is made without a shell, quote and all
	    --glstate   a host's GL state, dirtied before InitGL and every draw,
	                comes back as it was, and none of it reaches the picture

	    --out f.png [--size WxH] [--frames N] [--fps N] [--audio PRESET]
	                [--audio-bpm N] [--host-bpm N] [--set "Name=value" ...]
	                [--repeat N]
	    --pipe      raw RGBA frames on stdout, for the video pipeline
	    --repeat N  (--out, --pipe) each instant drawn N times at one host
	                time, as Resolume draws it; the frame is the last draw's.
	                verify.sh holds --repeat 3 to --repeat 1, byte for byte
	    --audio house  the release video's groove rendered as audio, through
	                the FFT like a --wav (the other presets are one-frame bursts)

	Every physics check carries its own negative control: the model perturbed
	in one named way (`TrackerDebug`, or the plugin's `debugFractionalScale`),
	and the check asserted to FAIL against it. A check that cannot fail is not
	one.

	## Where the measuring happens

	The clock, the ring, the onsets, the pitches and the detected tempo are
	claims about `source/tracker/`, so they are measured on the tracker's
	published state with no rasteriser in the room: `--timing`, `--onset`,
	`--prime`, `--pitch`, `--ring`, `--detected`, `--groove`, `--names` and
	`--font` open no GL context at all and give the same answer on a GPU-less runner by
	construction. `--grid` is the one check that reads pixels, and what it
	asserts is a property no rasteriser can bend: at Scale s every s x s block
	of the output aligned to the plugin's own origin is one colour, the blocks
	outside the screen are the theme's background, and a cell's block is the
	font table's bits at that scale, exactly.

	## The synthetic input

	There is no host, so the spectrum is written straight into the buffer
	parameter with `SetParamElementValue`, the same call a host makes, and
	the tempo with `SetBeatInfo`. `Synth` makes deterministic spectra: a
	burst, a tone, a metronome, a drum pattern, stationary noise, silence.
	`--wav` takes a real audio file through a 2048-point FFT folded into 64
	linear bins, and `--spectrum` takes macroblock's one-line-per-frame file.
	All three arrive through the same buffer parameter.

	## --pipe

	The fleet's frame format: raw RGBA, top row first, on stdout, until
	`--frames` or until the reader hangs up. `--script` is `frame  Parameter
	Name  value` (or `frame  Name=value`) lines, held before the first key and
	after the last and linear between. Two pseudo-parameters are accepted in
	a script and nowhere else: `Host BPM` (delivered through SetBeatInfo) and
	`Bin N` for N in 0..63 (written into the Audio buffer, over whatever
	`--audio`/`--wav`/`--spectrum` put there). Time is the frame counter:
	frame n is `SetTime( n / fps )`.

	    pntest --pipe --size 1920x1080 --fps 60 --wav track.wav --host-bpm 124 \
	      | ffmpeg -f rawvideo -pix_fmt rgba -s 1920x1080 -r 60 -i - out.mov

	SIGPIPE is ignored, so a reader that hangs up makes the write fail and the
	take end with a message on stderr and **exit status 1**, never a silent
	141. That includes `--frames 0` (run until the reader hangs up): the only
	way that mode ends is the hang-up, so it always exits 1; use `--frames N`
	for a take that can end cleanly.
*/
#include <OpenGL/OpenGL.h>
#include <OpenGL/gl3.h>

#include <zlib.h>

#include <algorithm>
#include <cctype>
#include <chrono>
#include <cmath>
#include <complex>
#include <csignal>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <fstream>
#include <functional>
#include <map>
#include <memory>
#include <sstream>
#include <string>
#include <thread>
#include <vector>

#include <arpa/inet.h>
#include <fcntl.h>
#include <netinet/in.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <unistd.h>

#include "Diag.h"
#include "Font.h"
#include "Pattern.h"
#include "tracker/Bands.h"

using namespace pattern;

static int failures = 0;
static void Check( bool ok, const std::string& what )
{
	std::printf( "  %s %s\n", ok ? "ok  " : "FAIL", what.c_str() );
	if( !ok )
		++failures;
}

static std::string F( double v, int places = 3 )
{
	char buffer[ 64 ];
	std::snprintf( buffer, sizeof( buffer ), "%.*f", places, v );
	return buffer;
}

namespace
{
constexpr int kBins = bands::kBins;

//---------------------------------------------------------------------------
// A PNG writer. zlib ships with the OS. Carried from graticule via needle.
//---------------------------------------------------------------------------
void putU32( std::vector< unsigned char >& out, uint32_t value )
{
	out.push_back( static_cast< unsigned char >( value >> 24 ) );
	out.push_back( static_cast< unsigned char >( value >> 16 ) );
	out.push_back( static_cast< unsigned char >( value >> 8 ) );
	out.push_back( static_cast< unsigned char >( value ) );
}

void putChunk( std::vector< unsigned char >& out, const char* type, const std::vector< unsigned char >& data )
{
	putU32( out, static_cast< uint32_t >( data.size() ) );
	const size_t start = out.size();
	out.insert( out.end(), type, type + 4 );
	out.insert( out.end(), data.begin(), data.end() );
	uLong crc = crc32( 0L, Z_NULL, 0 );
	crc       = crc32( crc, out.data() + start, static_cast< uInt >( 4 + data.size() ) );
	putU32( out, static_cast< uint32_t >( crc ) );
}

bool writePng( const std::string& path, int width, int height, const std::vector< unsigned char >& rgba )
{
	std::vector< unsigned char > raw;
	raw.reserve( static_cast< size_t >( height ) * ( 1 + static_cast< size_t >( width ) * 4 ) );
	for( int y = 0; y < height; ++y )
	{
		raw.push_back( 0 );
		const unsigned char* row = rgba.data() + static_cast< size_t >( y ) * width * 4;
		raw.insert( raw.end(), row, row + static_cast< size_t >( width ) * 4 );
	}
	uLongf                       compressedSize = compressBound( static_cast< uLong >( raw.size() ) );
	std::vector< unsigned char > compressed( compressedSize );
	if( compress2( compressed.data(), &compressedSize, raw.data(), static_cast< uLong >( raw.size() ), 6 ) != Z_OK )
		return false;
	compressed.resize( compressedSize );

	std::vector< unsigned char > png = { 0x89, 'P', 'N', 'G', 0x0d, 0x0a, 0x1a, 0x0a };
	std::vector< unsigned char > header;
	putU32( header, static_cast< uint32_t >( width ) );
	putU32( header, static_cast< uint32_t >( height ) );
	header.push_back( 8 );
	header.push_back( 6 );
	header.push_back( 0 );
	header.push_back( 0 );
	header.push_back( 0 );
	putChunk( png, "IHDR", header );
	putChunk( png, "IDAT", compressed );
	putChunk( png, "IEND", {} );

	std::FILE* file = std::fopen( path.c_str(), "wb" );
	if( file == nullptr )
		return false;
	const size_t written = std::fwrite( png.data(), 1, png.size(), file );
	std::fclose( file );
	return written == png.size();
}

//---------------------------------------------------------------------------
// GL plumbing.
//---------------------------------------------------------------------------
CGLContextObj createContext()
{
	// PNTEST_RENDERER=software asks for Apple's software renderer outright,
	// which is what a GPU-less CI runner falls back to.
	const char* renderer = std::getenv( "PNTEST_RENDERER" );
	if( renderer != nullptr && std::strcmp( renderer, "software" ) == 0 )
	{
		CGLPixelFormatAttribute sw[] = { kCGLPFAOpenGLProfile, (CGLPixelFormatAttribute)kCGLOGLPVersion_3_2_Core,
										 kCGLPFARendererID, (CGLPixelFormatAttribute)kCGLRendererGenericFloatID,
										 kCGLPFAColorSize, (CGLPixelFormatAttribute)24, (CGLPixelFormatAttribute)0 };
		CGLPixelFormatObj       pix  = nullptr;
		GLint                   npix = 0;
		CGLContextObj           ctx  = nullptr;
		if( CGLChoosePixelFormat( sw, &pix, &npix ) != kCGLNoError || pix == nullptr ||
			CGLCreateContext( pix, nullptr, &ctx ) != kCGLNoError )
			return nullptr;
		CGLSetCurrentContext( ctx );
		std::printf( "renderer: %s\n", reinterpret_cast< const char* >( glGetString( GL_RENDERER ) ) );
		return ctx;
	}
	CGLPixelFormatAttribute attrs[] = { kCGLPFAOpenGLProfile, (CGLPixelFormatAttribute)kCGLOGLPVersion_3_2_Core,
										kCGLPFAAccelerated, kCGLPFAColorSize, (CGLPixelFormatAttribute)24,
										(CGLPixelFormatAttribute)0 };
	CGLPixelFormatObj       pix  = nullptr;
	GLint                   npix = 0;
	if( CGLChoosePixelFormat( attrs, &pix, &npix ) != kCGLNoError || pix == nullptr )
	{
		// No accelerated context (a CI runner): take whatever there is.
		CGLPixelFormatAttribute soft[] = { kCGLPFAOpenGLProfile, (CGLPixelFormatAttribute)kCGLOGLPVersion_3_2_Core,
										   kCGLPFAColorSize, (CGLPixelFormatAttribute)24, (CGLPixelFormatAttribute)0 };
		if( CGLChoosePixelFormat( soft, &pix, &npix ) != kCGLNoError || pix == nullptr )
			return nullptr;
	}
	CGLContextObj ctx = nullptr;
	if( CGLCreateContext( pix, nullptr, &ctx ) != kCGLNoError )
		return nullptr;
	CGLSetCurrentContext( ctx );
	return ctx;
}

bool openGL()
{
	static CGLContextObj ctx = nullptr;
	if( ctx == nullptr )
		ctx = createContext();
	if( ctx == nullptr )
		std::printf( "no GL context\n" );
	return ctx != nullptr;
}

struct Target
{
	GLuint fbo = 0, colour = 0;
	int    w = 0, h = 0;

	Target( int width, int height ) : w( width ), h( height )
	{
		glGenTextures( 1, &colour );
		glBindTexture( GL_TEXTURE_2D, colour );
		glTexImage2D( GL_TEXTURE_2D, 0, GL_RGBA8, w, h, 0, GL_RGBA, GL_UNSIGNED_BYTE, nullptr );
		glBindTexture( GL_TEXTURE_2D, 0 );
		glGenFramebuffers( 1, &fbo );
		glBindFramebuffer( GL_FRAMEBUFFER, fbo );
		glFramebufferTexture2D( GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, colour, 0 );
		glBindFramebuffer( GL_FRAMEBUFFER, 0 );
	}
	~Target()
	{
		glDeleteFramebuffers( 1, &fbo );
		glDeleteTextures( 1, &colour );
	}
};

/// Top-down RGBA, so (x, y) indexes the way the screen is laid out.
struct Image
{
	int                          w = 0, h = 0;
	std::vector< unsigned char > px;

	const unsigned char* at( int x, int y ) const
	{
		static const unsigned char zero[ 4 ] = { 0, 0, 0, 0 };
		if( x < 0 || y < 0 || x >= w || y >= h )
			return zero;
		return px.data() + ( static_cast< size_t >( y ) * w + x ) * 4;
	}
	bool is( int x, int y, const float* rgb, int tol = 1 ) const
	{
		const unsigned char* p = at( x, y );
		for( int c = 0; c < 3; ++c )
			if( std::abs( p[ c ] - static_cast< int >( std::lround( rgb[ c ] * 255.0f ) ) ) > tol )
				return false;
		return true;
	}
	bool same( int x, int y, int x2, int y2 ) const { return std::memcmp( at( x, y ), at( x2, y2 ), 4 ) == 0; }
	std::string str( int x, int y ) const
	{
		const unsigned char* p = at( x, y );
		return "(" + std::to_string( p[ 0 ] ) + "," + std::to_string( p[ 1 ] ) + "," + std::to_string( p[ 2 ] ) +
			   "," + std::to_string( p[ 3 ] ) + ")";
	}
};

Image readBack( const Target& t )
{
	std::vector< unsigned char > raw( static_cast< size_t >( t.w ) * t.h * 4 );
	glBindFramebuffer( GL_FRAMEBUFFER, t.fbo );
	glReadPixels( 0, 0, t.w, t.h, GL_RGBA, GL_UNSIGNED_BYTE, raw.data() );
	glBindFramebuffer( GL_FRAMEBUFFER, 0 );
	Image img;
	img.w = t.w;
	img.h = t.h;
	img.px.resize( raw.size() );
	for( int y = 0; y < t.h; ++y )
		std::memcpy( img.px.data() + static_cast< size_t >( y ) * t.w * 4,
					 raw.data() + static_cast< size_t >( t.h - 1 - y ) * t.w * 4, static_cast< size_t >( t.w ) * 4 );
	return img;
}

//---------------------------------------------------------------------------
// Synthetic spectra. Deterministic: the jitter is an integer hash of (frame,
// bin), so two runs give the same bins and two machines the same picture.
//---------------------------------------------------------------------------
uint32_t hashU( uint32_t x )
{
	x ^= x >> 16;
	x *= 0x7feb352du;
	x ^= x >> 15;
	x *= 0x846ca68bu;
	x ^= x >> 16;
	return x;
}
/// -1..1
double jitter( int frame, int bin, int salt = 0 )
{
	const uint32_t h = hashU( static_cast< uint32_t >( frame ) * 73856093u ^ static_cast< uint32_t >( bin ) * 19349663u ^
							  static_cast< uint32_t >( salt ) * 83492791u );
	return static_cast< double >( h & 0xffffffu ) / static_cast< double >( 0xffffffu ) * 2.0 - 1.0;
}

struct Synth
{
	enum Kind
	{
		Silence,
		Noise,    ///< stationary: 0.3 in every bin, +-5 % per frame
		Tone,     ///< a steady peak at `bin`
		Metronome,///< one-frame bursts in bins 4..6 on every beat
		Beats,    ///< a drum pattern at `bpm`: kick, snare, hats, a bass note
		Sweep     ///< a tone rising one bin every half second
	};
	Kind   kind = Silence;
	double bpm  = 120.0;
	int    bin  = 8;
	double fps  = 60.0;

	static bool parse( const std::string& s, Synth& out )
	{
		if( s == "silence" )
			out.kind = Silence;
		else if( s == "noise" )
			out.kind = Noise;
		else if( s == "metronome" )
			out.kind = Metronome;
		else if( s == "beats" )
			out.kind = Beats;
		else if( s == "sweep" )
			out.kind = Sweep;
		else if( s.rfind( "tone", 0 ) == 0 )
		{
			out.kind = Tone;
			if( s.size() > 5 && s[ 4 ] == ':' )
				out.bin = std::atoi( s.c_str() + 5 );
		}
		else
			return false;
		return true;
	}

	/// Whether frame `frame` is the first frame of a new beat subdivision:
	/// `per` subdivisions a beat.
	bool onsetAt( int frame, int per ) const
	{
		const double t0 = ( frame - 1 ) / fps, t1 = frame / fps;
		const double rate = bpm / 60.0 * per;
		return frame == 0 || std::floor( t1 * rate ) != std::floor( t0 * rate );
	}
	int beatIndex( int frame ) const { return static_cast< int >( std::floor( frame / fps * bpm / 60.0 ) ); }

	void bins( int frame, float* out ) const
	{
		for( int j = 0; j < kBins; ++j )
			out[ j ] = 0.0f;
		switch( kind )
		{
		case Silence:
			break;
		case Noise:
			for( int j = 0; j < kBins; ++j )
				out[ j ] = static_cast< float >( 0.3 * ( 1.0 + 0.05 * jitter( frame, j ) ) );
			break;
		case Tone:
			for( int j = 0; j < kBins; ++j )
				out[ j ] = static_cast< float >( 0.005 * ( 1.0 + 0.5 * jitter( frame, j ) ) );
			if( bin >= 0 && bin < kBins )
				out[ bin ] = 0.8f;
			if( bin - 1 >= 0 )
				out[ bin - 1 ] = 0.2f;
			if( bin + 1 < kBins )
				out[ bin + 1 ] = 0.2f;
			break;
		case Metronome:
			for( int j = 0; j < kBins; ++j )
				out[ j ] = static_cast< float >( 0.02 * ( 1.0 + 0.5 * jitter( frame, j ) ) );
			if( onsetAt( frame, 1 ) )
				for( int j = 4; j <= 6; ++j )
					out[ j ] = 1.0f;
			break;
		case Beats:
		{
			for( int j = 0; j < kBins; ++j )
				out[ j ] = static_cast< float >( 0.01 * ( 1.0 + 0.5 * jitter( frame, j ) ) );
			const int beat = beatIndex( frame );
			// Kick on every beat, two frames long, with a decaying tail.
			if( onsetAt( frame, 1 ) || onsetAt( frame - 1, 1 ) )
				for( int j = 0; j <= 1; ++j )
					out[ j ] = onsetAt( frame, 1 ) ? 1.0f : 0.6f;
			// Snare on beats 2 and 4.
			if( ( beat % 4 == 1 || beat % 4 == 3 ) && ( onsetAt( frame, 1 ) || onsetAt( frame - 1, 1 ) ) )
				for( int j = 8; j <= 12; ++j )
					out[ j ] = onsetAt( frame, 1 ) ? 0.7f : 0.4f;
			// Hats on every eighth.
			if( onsetAt( frame, 2 ) )
				for( int j = 40; j <= 56; ++j )
					out[ j ] = 0.25f;
			// A bass note that changes pitch every bar: bins 2..5 in turn.
			const int bassBin = 2 + ( beat / 4 ) % 4;
			if( onsetAt( frame, 1 ) && beat % 2 == 0 )
				out[ bassBin ] = 0.9f;
			else
				out[ bassBin ] = std::max( out[ bassBin ], 0.3f );
			break;
		}
		case Sweep:
		{
			for( int j = 0; j < kBins; ++j )
				out[ j ] = static_cast< float >( 0.005 * ( 1.0 + 0.5 * jitter( frame, j ) ) );
			const int b = static_cast< int >( std::floor( frame / fps * 2.0 ) ) % kBins;
			out[ b ]    = 0.8f;
			break;
		}
		}
	}
};

//---------------------------------------------------------------------------
// A WAV reader and a 2048-point FFT, folded into 64 linear bins -- so the
// video pipeline can drive the plugin from music through the real audio
// input path.
//---------------------------------------------------------------------------
struct Wav
{
	double               rate = 0.0;
	std::vector< float > mono;

	static uint32_t u32( const unsigned char* p ) { return p[ 0 ] | p[ 1 ] << 8 | p[ 2 ] << 16 | static_cast< uint32_t >( p[ 3 ] ) << 24; }
	static uint16_t u16( const unsigned char* p ) { return static_cast< uint16_t >( p[ 0 ] | p[ 1 ] << 8 ); }

	bool load( const std::string& path, std::string& error )
	{
		std::ifstream file( path, std::ios::binary );
		if( !file )
		{
			error = "cannot open " + path;
			return false;
		}
		std::vector< unsigned char > bytes( ( std::istreambuf_iterator< char >( file ) ), std::istreambuf_iterator< char >() );
		if( bytes.size() < 12 || std::memcmp( bytes.data(), "RIFF", 4 ) != 0 || std::memcmp( bytes.data() + 8, "WAVE", 4 ) != 0 )
		{
			error = path + ": not a RIFF WAVE file";
			return false;
		}
		int      format = 0, channels = 0, bits = 0;
		size_t   dataAt = 0, dataLen = 0;
		size_t   at     = 12;
		while( at + 8 <= bytes.size() )
		{
			const uint32_t len = u32( bytes.data() + at + 4 );
			if( std::memcmp( bytes.data() + at, "fmt ", 4 ) == 0 && len >= 16 )
			{
				format   = u16( bytes.data() + at + 8 );
				channels = u16( bytes.data() + at + 10 );
				rate     = u32( bytes.data() + at + 12 );
				bits     = u16( bytes.data() + at + 22 );
				if( format == 0xFFFE && len >= 40 )
					format = u16( bytes.data() + at + 32 );// WAVE_FORMAT_EXTENSIBLE: the sub-format's first word
			}
			else if( std::memcmp( bytes.data() + at, "data", 4 ) == 0 )
			{
				dataAt  = at + 8;
				dataLen = std::min< size_t >( len, bytes.size() - dataAt );
			}
			at += 8 + len + ( len & 1 );
		}
		if( channels <= 0 || rate <= 0.0 || dataLen == 0 )
		{
			error = path + ": no fmt or data chunk";
			return false;
		}
		const bool   isFloat = format == 3;
		const int    bytesPer = bits / 8;
		if( !( ( isFloat && bits == 32 ) || ( format == 1 && ( bits == 8 || bits == 16 || bits == 24 || bits == 32 ) ) ) )
		{
			error = path + ": unsupported format " + std::to_string( format ) + " at " + std::to_string( bits ) + " bits";
			return false;
		}
		const size_t frames = dataLen / static_cast< size_t >( bytesPer * channels );
		mono.resize( frames );
		const unsigned char* p = bytes.data() + dataAt;
		for( size_t i = 0; i < frames; ++i )
		{
			double sum = 0.0;
			for( int c = 0; c < channels; ++c, p += bytesPer )
			{
				double v = 0.0;
				if( isFloat )
				{
					float f;
					std::memcpy( &f, p, 4 );
					v = f;
				}
				else if( bits == 8 )
					v = ( static_cast< int >( p[ 0 ] ) - 128 ) / 128.0;
				else if( bits == 16 )
					v = static_cast< int16_t >( u16( p ) ) / 32768.0;
				else if( bits == 24 )
					v = ( static_cast< int32_t >( ( p[ 0 ] << 8 | p[ 1 ] << 16 | static_cast< uint32_t >( p[ 2 ] ) << 24 ) ) >> 8 ) / 8388608.0;
				else
					v = static_cast< int32_t >( u32( p ) ) / 2147483648.0;
				sum += v;
			}
			mono[ i ] = static_cast< float >( sum / channels );
		}
		return true;
	}

	/// The 64-bin spectrum of the block of 2048 samples ending at `seconds`:
	/// Hann window, radix-2 FFT, 1024 bins summed in power sixteen at a time,
	/// magnitude normalised so a full-scale sine reads about 1.0 in its bin.
	void bins( double seconds, float* out ) const
	{
		constexpr int N = 2048;
		static std::vector< std::complex< double > > x( N );
		const long end = static_cast< long >( std::llround( seconds * rate ) );
		for( int i = 0; i < N; ++i )
		{
			const long  s = end - N + i;
			const double v = ( s >= 0 && s < static_cast< long >( mono.size() ) ) ? mono[ static_cast< size_t >( s ) ] : 0.0;
			const double w = 0.5 - 0.5 * std::cos( 2.0 * M_PI * i / N );
			x[ i ]         = v * w;
		}
		// In-place iterative radix-2.
		for( int i = 1, j = 0; i < N; ++i )
		{
			int bit = N >> 1;
			for( ; j & bit; bit >>= 1 )
				j ^= bit;
			j ^= bit;
			if( i < j )
				std::swap( x[ i ], x[ j ] );
		}
		for( int len = 2; len <= N; len <<= 1 )
		{
			const std::complex< double > wl( std::cos( -2.0 * M_PI / len ), std::sin( -2.0 * M_PI / len ) );
			for( int i = 0; i < N; i += len )
			{
				std::complex< double > w( 1.0, 0.0 );
				for( int k = 0; k < len / 2; ++k )
				{
					const std::complex< double > u = x[ i + k ], v = x[ i + k + len / 2 ] * w;
					x[ i + k ]           = u + v;
					x[ i + k + len / 2 ] = u - v;
					w *= wl;
				}
			}
		}
		const double norm = N / 4.0;
		for( int b = 0; b < kBins; ++b )
		{
			double power = 0.0;
			for( int k = b * 16; k < ( b + 1 ) * 16; ++k )
				power += std::norm( x[ k ] );
			out[ b ] = static_cast< float >( std::sqrt( power ) / norm );
		}
	}
};

/// One row of kBins numbers per line; `#` starts a comment. A row with the
/// wrong count is refused, because a short row silently padded with zeros
/// would read as a quieter signal than the one analysed.
std::vector< std::vector< float > > loadSpectrum( const std::string& path, std::string& error )
{
	std::vector< std::vector< float > > rows;
	std::ifstream                       file( path );
	if( !file )
	{
		error = "cannot open " + path;
		return rows;
	}
	std::string line;
	int         lineNumber = 0;
	while( std::getline( file, line ) )
	{
		++lineNumber;
		const size_t hash = line.find( '#' );
		if( hash != std::string::npos )
			line.erase( hash );
		std::istringstream   in( line );
		std::vector< float > row;
		float                v = 0.0f;
		while( in >> v )
			row.push_back( v );
		if( row.empty() )
			continue;
		if( static_cast< int >( row.size() ) != kBins )
		{
			error = path + ":" + std::to_string( lineNumber ) + ": " + std::to_string( row.size() ) + " bins, expected " +
					std::to_string( kBins );
			return {};
		}
		rows.push_back( std::move( row ) );
	}
	return rows;
}

//---------------------------------------------------------------------------
// The plugin, driven the way a host drives it.
//---------------------------------------------------------------------------
unsigned int paramByName( PatternPlugin& p, const std::string& name )
{
	for( unsigned int id = 0; id < PT_COUNT_; ++id )
	{
		const char* n = p.GetParamName( id );
		if( n != nullptr && name == n )
			return id;
	}
	return PT_COUNT_;
}

void inject( PatternPlugin& p, const float* bins )
{
	for( int i = 0; i < kBins; ++i )
		p.SetParamElementValue( PT_AUDIO, static_cast< unsigned >( i ), bins[ i ] );
}

void injectSilence( PatternPlugin& p )
{
	float bins[ kBins ] = {};
	inject( p, bins );
}

/// A burst: `level` in bins [from, to], silence elsewhere.
void injectBurst( PatternPlugin& p, int from, int to, float level )
{
	float bins[ kBins ] = {};
	for( int j = std::max( 0, from ); j <= std::min( kBins - 1, to ); ++j )
		bins[ j ] = level;
	inject( p, bins );
}

/// Manual tempo at exactly 130 BPM (0.5 maps to 60 + 70): a period that is
/// exactly representable arithmetic, which --timing needs and the others
/// might as well share.
void manual130( PatternPlugin& p )
{
	p.SetFloatParameter( PT_TEMPO_SOURCE, 2.0f );
	p.SetFloatParameter( PT_BPM, 0.5f );
}

int writtenCells( const Tracker& t, int rows, int channels )
{
	int n = 0;
	for( int r = 0; r < rows; ++r )
		for( int k = 0; k < channels; ++k )
			n += t.At( r, k ).written ? 1 : 0;
	return n;
}

int channelOfBin( const Tracker& t, int j )
{
	const int channels = t.Settings().channels;
	for( int k = 0; k < channels; ++k )
		if( j >= t.BandEdge( k ) && j < t.BandEdge( k + 1 ) )
			return k;
	return -1;
}

struct Gl
{
	PatternPlugin& plugin;
	Target         target;

	Gl( PatternPlugin& p, int w, int h ) : plugin( p ), target( w, h )
	{
		FFGLViewportStruct vp = { 0, 0, static_cast< FFUInt32 >( w ), static_cast< FFUInt32 >( h ) };
		if( plugin.InitGL( &vp ) != FF_SUCCESS )
			std::printf( "  InitGL FAILED\n" );
	}
	~Gl() { plugin.DeInitGL(); }

	/// One host draw at host time `t`: the sentinel cleared, SetTime, ProcessOpenGL.
	void draw( double t )
	{
		ProcessOpenGLStruct gl = {};
		gl.HostFBO             = target.fbo;
		glBindFramebuffer( GL_FRAMEBUFFER, target.fbo );
		glViewport( 0, 0, target.w, target.h );
		glClearColor( 1.0f, 0.0f, 1.0f, 1.0f );// a sentinel no palette entry uses
		glClear( GL_COLOR_BUFFER_BIT );
		glBindFramebuffer( GL_FRAMEBUFFER, 0 );
		plugin.SetTime( t );
		plugin.ProcessOpenGL( &gl );
	}

	Image frame( double t )
	{
		draw( t );
		return readBack( target );
	}

	/// `--repeat N`: the instant drawn N times at the same host time, as
	/// Resolume draws a clip for its preview, its output and its thumbnails;
	/// the picture is the last draw's.
	Image frame( double t, int repeat )
	{
		for( int k = 1; k < repeat; ++k )
			draw( t );
		return frame( t );
	}
};

struct Raster
{
	int w, h;
};
const Raster kRasters[] = { { 640, 360 }, { 320, 180 } };
} // namespace

//---------------------------------------------------------------------------
// --timing
//---------------------------------------------------------------------------
namespace
{
struct TimingCase
{
	const char* name;
	int         bpm;    ///< delivered through SetBeatInfo, or 130 by the Manual control
	bool        manual; ///< true: Tempo Source Manual at 130
	int         speed;
	int         fps;
	int         swingQ; ///< swing in quarters of a row: 0 or 1 (0.25)
	int         rows;   ///< 64 or 32
	int64_t     epochFrames;
};

/// Frames `f` = 0..n-1 of a host at `fps` whose clock started `epochFrames`
/// frames ago, sent in MILLISECONDS as Resolume sends them. Returns the
/// number of frames whose cursor was not where the exact arithmetic says.
int measureTiming( const TimingCase& c, int n, bool floatPhase, int64_t& worstFrame )
{
	PatternPlugin p;
	p.ForceMillisecondsClock();
	p.StateForTest().debug.floatPhase = floatPhase;
	if( c.manual )
		manual130( p );
	else
		p.SetBeatInfo( static_cast< float >( c.bpm ), 0.0f );
	p.SetFloatParameter( PT_SPEED, static_cast< float >( c.speed ) );
	p.SetFloatParameter( PT_SWING, c.swingQ == 0 ? 0.0f : 0.5f );// 0.5 of the control is 0.25 of a row
	p.SetFloatParameter( PT_ROWS, c.rows == 32 ? 1.0f : 0.0f );
	injectSilence( p );

	const int64_t b = c.bpm, s = c.speed, f = c.fps;
	int           wrong = 0;
	worstFrame          = -1;
	for( int64_t i = 0; i < n; ++i )
	{
		const int64_t frame = c.epochFrames + i;
		p.SetTime( static_cast< double >( frame ) * 1000.0 / static_cast< double >( f ) );
		p.Advance( p.TickClock() );

		// rows since frame 0 = i / fps / ( speed x 2.5 / bpm ) = 2 i b / ( 5 s f ),
		// in exact integers. With swing 1/4: pair P = floor( raw / 2 ), and the
		// odd row starts at raw >= 2P + 5/4, i.e. 8 i b >= ( 8 P + 5 ) x 5 s f.
		int64_t expected;
		if( c.swingQ == 0 )
			expected = ( 2 * i * b ) / ( 5 * s * f );
		else
		{
			const int64_t P = ( i * b ) / ( 5 * s * f );
			expected        = 2 * P + ( 8 * i * b >= ( 8 * P + 5 ) * 5 * s * f ? 1 : 0 );
		}
		if( p.State().RowsElapsed() != expected || p.State().Row() != static_cast< int >( expected % c.rows ) )
		{
			++wrong;
			if( worstFrame < 0 )
				worstFrame = i;
		}
	}
	return wrong;
}
} // namespace

int runTiming()
{
	std::printf( "the cursor against the tracker's clock, from a host at Resolume's magnitude\n\n"
				 "  row period T = Speed x 2.5 / BPM; expected rows = floor( 2 i BPM / ( 5 Speed fps ) ) in int64;\n"
				 "  host time in milliseconds from frame 29,940,000 at 60 fps (= 499,000,000 ms)\n\n" );

	// 499,000,000 ms at each host rate, as a frame count.
	const TimingCase cases[] = {
		{ "host 125 BPM, speed 6, 60 fps, 64 rows", 125, false, 6, 60, 0, 64, 29940000 },
		{ "host 140 BPM, speed 3, 50 fps, 32 rows", 140, false, 3, 50, 0, 32, 24950000 },
		{ "host 100 BPM, speed 8, 30 fps", 100, false, 8, 30, 0, 64, 14970000 },
		{ "manual 130 BPM, speed 6, 60 fps", 130, true, 6, 60, 0, 64, 29940000 },
		{ "host 125 BPM, speed 6, 60 fps, swing 1/4 row", 125, false, 6, 60, 1, 64, 29940000 },
		{ "host 125 BPM, speed 6, 60 fps, from frame 0", 125, false, 6, 60, 0, 64, 0 },
	};
	for( const TimingCase& c : cases )
	{
		const int n = 600 * c.fps;// ten minutes
		int64_t   first = -1;
		const int wrong = measureTiming( c, n, false, first );
		Check( wrong == 0, std::string( c.name ) + ": " + std::to_string( n ) + " frames, " + std::to_string( wrong ) +
							   " wrong" + ( wrong > 0 ? " (first at frame " + std::to_string( first ) + ")" : "" ) );
	}

	// A tempo change mid-run carries the phase across: the rows elapsed never
	// jump backwards or by more than one row per frame.
	{
		PatternPlugin p;
		p.ForceSecondsClock();
		p.SetBeatInfo( 125.0f, 0.0f );
		injectSilence( p );
		int     jumps = 0;
		int64_t last  = 0;
		for( int i = 0; i < 3600; ++i )
		{
			if( i == 1200 )
				p.SetBeatInfo( 90.0f, 0.0f );
			if( i == 2400 )
				p.SetBeatInfo( 180.0f, 0.0f );
			p.Advance( 40.0 + i / 60.0 );
			const int64_t now = p.State().RowsElapsed();
			if( now < last || now > last + 1 )
				++jumps;
			last = now;
		}
		Check( jumps == 0, "a tempo change (125 -> 90 -> 180 BPM) carries the phase across: no row jumps in a minute (" +
							   std::to_string( jumps ) + ")" );
	}

	std::printf( "\n  negative control -- must FAIL:\n" );
	{
		int64_t   first = -1;
		const int wrong = measureTiming( cases[ 0 ], 36000, true, first );
		Check( wrong > 0, "the phase kept in float at 499 million ms is rejected (" + std::to_string( wrong ) +
							  " of 36000 frames wrong, first at " + std::to_string( first ) + ")" );
	}
	return failures == 0 ? 0 : 1;
}

//---------------------------------------------------------------------------
// --onset
//---------------------------------------------------------------------------
namespace
{
/// Fresh plugin, silence primed, a one-frame burst filling band k at frame
/// `burstFrame`, held for `hold` frames. Returns the number of cells written
/// anywhere, and whether channel k on the row current at the burst holds one.
struct OnsetResult
{
	int  written = 0;
	bool inPlace = false;
	int  sample  = 0;
	int  volume  = 0;
};

OnsetResult onsetOnce( int channels, int law, int k, int burstFrame, int hold, bool levelDetector )
{
	PatternPlugin p;
	p.ForceSecondsClock();
	manual130( p );
	p.SetFloatParameter( PT_CHANNELS, channels == 8 ? 1.0f : 0.0f );
	p.SetFloatParameter( PT_BIN_LAW, static_cast< float >( law ) );
	p.StateForTest().debug.levelDetector = levelDetector;

	OnsetResult r;
	int         rowAtBurst = -1;
	for( int f = 0; f < burstFrame + hold + 30; ++f )
	{
		if( f >= burstFrame && f < burstFrame + hold )
			injectBurst( p, p.State().BandEdge( k ), p.State().BandEdge( k + 1 ) - 1, 1.0f );
		else
			injectSilence( p );
		p.Advance( f / 60.0 );
		if( f == burstFrame )
		{
			rowAtBurst    = p.State().Row();
			const Cell& c = p.State().At( rowAtBurst, k );
			r.inPlace     = c.written;
			r.sample      = c.sample;
			r.volume      = c.volume;
		}
	}
	r.written = writtenCells( p.State(), 64, channels );
	return r;
}
} // namespace

int runOnset()
{
	std::printf( "a burst in band k writes one note in channel k on the current row, and nowhere else\n\n" );
	for( int channels : { 4, 8 } )
		for( int law : { 0, 1 } )
		{
			bool all = true, one = true, samples = true;
			for( int k = 0; k < channels; ++k )
			{
				const OnsetResult r = onsetOnce( channels, law, k, 30 + 5 * k, 1, false );
				all     = all && r.inPlace;
				one     = one && r.written == 1;
				samples = samples && r.sample == k + 1 && r.volume >= 1 && r.volume <= 64;
			}
			const std::string where = std::to_string( channels ) + " channels, " + ( law ? "Log" : "Linear" );
			Check( all, where + ": every channel's burst writes its own cell on the row current at that frame" );
			Check( one, where + ": and exactly one cell in the whole pattern" );
			Check( samples, where + ": with the channel number as the sample and a Cxx volume in 01..40" );
		}

	// A burst held across a row boundary writes once: the detector fires on
	// the rise, not on the level.
	{
		const OnsetResult r = onsetOnce( 4, 0, 1, 30, 8, false );
		Check( r.written == 1 && r.inPlace, "a burst held for 8 frames (over a row boundary) writes exactly one note (" +
												std::to_string( r.written ) + ")" );
	}

	std::printf( "\n  negative control -- must FAIL:\n" );
	{
		const OnsetResult r = onsetOnce( 4, 0, 1, 30, 8, true );
		Check( r.written > 1, "a detector that fires on level rather than change writes the held burst again on the next row (" +
								  std::to_string( r.written ) + " cells)" );
	}
	return failures == 0 ? 0 : 1;
}

//---------------------------------------------------------------------------
// --prime
//---------------------------------------------------------------------------
namespace
{
/// Loud stationary noise already playing when the clip starts, from a host
/// clock at `startSeconds`. Returns the cells written in the first second,
/// and whether a real onset at 1.5 s was then heard.
void primeRun( double startSeconds, bool noPrime, bool millis, int& falseNotes, bool& heardLater )
{
	PatternPlugin p;
	if( millis )
		p.ForceMillisecondsClock();
	else
		p.ForceSecondsClock();
	manual130( p );
	p.StateForTest().debug.noPrime = noPrime;
	Synth noise;
	noise.kind = Synth::Noise;

	float bins[ kBins ];
	for( int f = 0; f <= 60; ++f )
	{
		noise.bins( f, bins );
		inject( p, bins );
		const double t = startSeconds + f / 60.0;
		if( millis )
		{
			p.SetTime( t * 1000.0 );
			p.Advance( p.TickClock() );
		}
		else
			p.Advance( t );
	}
	falseNotes = writtenCells( p.State(), 64, 4 );

	// Then a real event: the noise, plus a burst four times its level in
	// channel 0's band, for one frame at 1.5 s.
	const int before = falseNotes;
	for( int f = 61; f <= 120; ++f )
	{
		noise.bins( f, bins );
		if( f == 90 )
			for( int j = p.State().BandEdge( 0 ); j < p.State().BandEdge( 1 ); ++j )
				bins[ j ] = 1.2f;
		inject( p, bins );
		const double t = startSeconds + f / 60.0;
		if( millis )
		{
			p.SetTime( t * 1000.0 );
			p.Advance( p.TickClock() );
		}
		else
			p.Advance( t );
	}
	heardLater = writtenCells( p.State(), 64, 4 ) > before;
}
} // namespace

int runPrime()
{
	std::printf( "frame one: loud audio already playing when the clip starts\n\n"
				 "  stationary noise, 0.3 in every bin +-5 %% a frame; the clip triggers at 40 s and at 499,000 s\n\n" );
	struct Case
	{
		const char* name;
		double      start;
		bool        millis;
	};
	const Case cases[] = { { "clock at 40 s", 40.0, false }, { "clock at 499,000,000 ms", 499000.0, true } };
	for( const Case& c : cases )
	{
		int  falseNotes = 0;
		bool heard      = false;
		primeRun( c.start, false, c.millis, falseNotes, heard );
		Check( falseNotes == 0, std::string( c.name ) + ": no false note in the first second (" + std::to_string( falseNotes ) + ")" );
		Check( heard, std::string( c.name ) + ": and a real onset at 1.5 s is still heard -- the detector is not deaf" );
	}

	// A repeated host time advances nothing and writes nothing.
	{
		PatternPlugin p;
		p.ForceSecondsClock();
		manual130( p );
		Synth noise;
		noise.kind = Synth::Noise;
		float bins[ kBins ];
		for( int f = 0; f < 10; ++f )
		{
			noise.bins( f, bins );
			inject( p, bins );
			p.Advance( 40.0 );
		}
		Check( p.State().RowsElapsed() == 0 && writtenCells( p.State(), 64, 4 ) == 0,
			   "ten frames at the same host time advance no row and write no note" );
	}

	std::printf( "\n  negative control -- must FAIL:\n" );
	{
		int  falseNotes = 0;
		bool heard      = false;
		primeRun( 40.0, true, false, falseNotes, heard );
		Check( falseNotes > 0, "an unprimed detector writes false notes in the first second (" + std::to_string( falseNotes ) + ")" );
	}
	return failures == 0 ? 0 : 1;
}

//---------------------------------------------------------------------------
// --pitch
//---------------------------------------------------------------------------
namespace
{
/// The harness's own reading of the bin law, written from Bands.h's comment
/// rather than by calling it.
double expectedHz( int j, int law, double fs )
{
	const double u = ( j + 0.5 ) / 64.0;
	return law == 1 ? 20.0 * std::pow( fs * 0.5 / 20.0, u ) : u * fs * 0.5;
}
int expectedNote( int j, int law, double fs, bool fold )
{
	const int midi = static_cast< int >( std::lround( 69.0 + 12.0 * std::log2( expectedHz( j, law, fs ) / 440.0 ) ) );
	int       n    = midi - 48;
	if( fold )
	{
		while( n < 0 )
			n += 12;
		while( n >= 36 )
			n -= 12;
	}
	return ( n >= 0 && n < 36 ) ? n : -1;
}

/// The note channel k wrote for a one-frame peak at bin j, or -2 for none.
int noteForBin( int j, int law, bool fold, double detune, unsigned int sampleRate )
{
	PatternPlugin p;
	p.ForceSecondsClock();
	manual130( p );
	p.SetFloatParameter( PT_BIN_LAW, static_cast< float >( law ) );
	p.SetFloatParameter( PT_FOLD, fold ? 1.0f : 0.0f );
	if( sampleRate != 0 )
		p.SetSampleRate( sampleRate );
	p.StateForTest().debug.detuneSemitones = detune;
	injectSilence( p );
	p.Advance( 0.0 );
	injectSilence( p );
	p.Advance( 1 / 60.0 );
	// The peak, with quieter neighbours so the band's loudest bin is j.
	float bins[ kBins ] = {};
	bins[ j ]           = 1.0f;
	if( j > 0 )
		bins[ j - 1 ] = 0.3f;
	if( j + 1 < kBins )
		bins[ j + 1 ] = 0.3f;
	inject( p, bins );
	p.Advance( 2 / 60.0 );
	const int   k = channelOfBin( p.State(), j );
	const Cell& c = p.State().At( p.State().Row(), k );
	return c.written ? c.note : -2;
}
} // namespace

int runPitch()
{
	std::printf( "a peak at bin j becomes the note the bin law predicts\n\n"
				 "  Linear: f = ( j + 1/2 ) / 64 x fs/2;  Log: f = 20 Hz x ( fs/2 / 20 )^(( j + 1/2 ) / 64);  A4 = 440;\n"
				 "  C-1..B-3 is MIDI 48..83 (the tracker's C-2 is middle C); fs 44100 unless the host says\n\n" );
	for( int law : { 0, 1 } )
		for( bool fold : { false, true } )
		{
			int wrong = 0, notes = 0, dashes = 0, nonMonotone = 0, lastNote = -1;
			for( int j = 0; j < kBins; ++j )
			{
				const int got  = noteForBin( j, law, fold, 0.0, 0 );
				const int want = expectedNote( j, law, 44100.0, fold );
				if( got != want )
					++wrong;
				if( got >= 0 )
					++notes;
				else if( got == -1 )
					++dashes;
				if( !fold && got >= 0 )
				{
					if( got < lastNote )
						++nonMonotone;
					lastNote = got;
				}
			}
			const std::string where = std::string( law ? "Log" : "Linear" ) + ( fold ? ", folded" : ", unfolded" );
			Check( wrong == 0, where + ": all 64 bins give the predicted note or --- (" + std::to_string( wrong ) + " differ; " +
								   std::to_string( notes ) + " notes, " + std::to_string( dashes ) + " dashes)" );
			if( !fold )
				Check( nonMonotone == 0, where + ": the note never falls as the bin rises" );
			if( fold )
				Check( dashes == 0 && notes == 64, where + ": folding leaves no bin without a note" );
		}
	// Unfolded, the two laws cover the range differently, which is the point
	// of the switch: under Linear at 44.1 kHz only the first few bins are in
	// C-1..B-3; under Log the bottom bin is below it and most of the middle is in.
	{
		int linearNotes = 0, logNotes = 0;
		for( int j = 0; j < kBins; ++j )
		{
			linearNotes += noteForBin( j, 0, false, 0.0, 0 ) >= 0;
			logNotes += noteForBin( j, 1, false, 0.0, 0 ) >= 0;
		}
		Check( linearNotes >= 1 && linearNotes <= 4 && logNotes > 12,
			   "unfolded, Linear puts " + std::to_string( linearNotes ) + " bins in range and Log " + std::to_string( logNotes ) +
				   " -- the laws differ, so the switch is not decorative" );
	}
	// The host's sample rate moves the notes.
	{
		const int at44 = noteForBin( 1, 0, true, 0.0, 44100 );
		const int at96 = noteForBin( 1, 0, true, 0.0, 96000 );
		Check( at44 != at96 && at96 == expectedNote( 1, 0, 96000.0, true ),
			   "SetSampleRate( 96000 ) moves bin 1 from " + std::string( bands::NoteName( at44 ) ) + " to " +
				   bands::NoteName( at96 ) + ", as predicted" );
	}

	std::printf( "\n  negative control -- must FAIL:\n" );
	{
		int wrong = 0;
		for( int j = 0; j < kBins; ++j )
			wrong += noteForBin( j, 1, true, 1.0, 0 ) != expectedNote( j, 1, 44100.0, true );
		Check( wrong > 32, "a pitch read one semitone sharp is rejected (" + std::to_string( wrong ) + " of 64 bins differ)" );
	}
	return failures == 0 ? 0 : 1;
}

//---------------------------------------------------------------------------
// --ring
//---------------------------------------------------------------------------
namespace
{
struct RingResult
{
	bool pass0Rows = true; ///< rows written on pass 0 only: cleared (or kept)
	bool pass1Rows = true; ///< rows written on both: carry pass 1's note
	bool untouched = true; ///< rows never written: empty
	int  clearedCount = 0;
};

RingResult ringRun( bool keep, bool noClear )
{
	PatternPlugin p;
	p.ForceSecondsClock();
	manual130( p );
	p.SetFloatParameter( PT_KEEP, keep ? 1.0f : 0.0f );
	p.StateForTest().debug.noClear = noClear;

	const std::vector< int > pass0 = { 4, 9, 20, 40, 63 };
	const std::vector< int > pass1 = { 9, 40 };
	int                      lastRow = -1;
	int64_t                  lastPass = -1;
	injectSilence( p );
	p.Advance( 0.0 );
	// Two full passes and a bit: 64 rows at 130 BPM, speed 6, are 7.38 s.
	for( int f = 1; f < 60 * 16; ++f )
	{
		// Onsets are placed on the first frame the cursor lands on a target row.
		const int     row  = p.State().Row();
		const int64_t pass = p.State().Pass();
		bool          fire = false;
		if( row != lastRow || pass != lastPass )
		{
			const auto& targets = pass == 0 ? pass0 : pass1;
			fire                = pass <= 1 && std::find( targets.begin(), targets.end(), row ) != targets.end();
		}
		lastRow  = row;
		lastPass = pass;
		if( fire )
			injectBurst( p, 0, p.State().BandEdge( 1 ) - 1, pass == 0 ? 1.0f : 0.5f );
		else
			injectSilence( p );
		p.Advance( f / 60.0 );
		if( p.State().Pass() >= 2 && p.State().Row() >= 1 )
			break;
	}

	// Note: the onset lands on the frame AFTER the cursor was seen on the
	// row, which is still the same row (a row is 6.9 frames long).
	RingResult r;
	for( int row = 0; row < 64; ++row )
	{
		const Cell& c        = p.State().At( row, 0 );
		const bool  in0      = std::find( pass0.begin(), pass0.end(), row ) != pass0.end();
		const bool  in1      = std::find( pass1.begin(), pass1.end(), row ) != pass1.end();
		if( in1 )
			r.pass1Rows = r.pass1Rows && c.written && c.pass == 1;
		else if( in0 )
		{
			if( keep )
				r.pass0Rows = r.pass0Rows && c.written && c.pass == 0;
			else
			{
				r.pass0Rows = r.pass0Rows && !c.written;
				r.clearedCount += !c.written;
			}
		}
		else
			r.untouched = r.untouched && !c.written;
	}
	return r;
}
} // namespace

int runRing()
{
	std::printf( "the ring: after 64 rows the next pass overwrites\n\n"
				 "  pass 0 writes rows 04 09 14 28 3F; pass 1 writes 09 28 only; read after pass 1 is complete\n\n" );
	{
		const RingResult r = ringRun( false, false );
		Check( r.pass0Rows, "Keep Notes off: rows written on pass 0 only are cleared to --- on pass 1 (" +
								std::to_string( r.clearedCount ) + " of 3)" );
		Check( r.pass1Rows, "rows written on both passes carry pass 1's note" );
		Check( r.untouched, "rows never written stay empty" );
	}
	{
		const RingResult r = ringRun( true, false );
		Check( r.pass0Rows, "Keep Notes on: rows written on pass 0 only survive pass 1" );
		Check( r.pass1Rows && r.untouched, "and pass 1's rows are overwritten, the rest still empty" );
	}
	// A jump of more than a pattern clears every row once.
	{
		PatternPlugin p;
		p.ForceSecondsClock();
		manual130( p );
		injectSilence( p );
		p.Advance( 0.0 );
		injectBurst( p, 0, p.State().BandEdge( 1 ) - 1, 1.0f );
		p.Advance( 1 / 60.0 );
		injectSilence( p );
		const int before = writtenCells( p.State(), 64, 4 );
		p.Advance( 60.0 );// 520 rows later
		Check( before == 1 && writtenCells( p.State(), 64, 4 ) == 0, "a jump of 520 rows clears the pattern (" +
																		 std::to_string( before ) + " -> " +
																		 std::to_string( writtenCells( p.State(), 64, 4 ) ) + ")" );
	}

	std::printf( "\n  negative control -- must FAIL:\n" );
	{
		const RingResult r = ringRun( false, true );
		Check( !r.pass0Rows, "a pass that never clears is rejected (" + std::to_string( r.clearedCount ) + " of 3 cleared)" );
	}
	return failures == 0 ? 0 : 1;
}

//---------------------------------------------------------------------------
// --detected
//---------------------------------------------------------------------------
namespace
{
/// A metronome at `bpm` for `seconds`, at `fps`. Returns the first time the
/// detected tempo was within +-1 of the truth, and whether it stayed there.
void detectRun( double bpm, double fps, double lagBias, double& settledAt, bool& stayed, double& finalBpm )
{
	PatternPlugin p;
	p.ForceSecondsClock();
	p.SetFloatParameter( PT_TEMPO_SOURCE, 1.0f );
	p.StateForTest().debug.lagBias = lagBias;
	Synth m;
	m.kind = Synth::Metronome;
	m.bpm  = bpm;
	m.fps  = fps;

	settledAt = -1.0;
	stayed    = true;
	float bins[ kBins ];
	const int frames = static_cast< int >( 12.0 * fps );
	for( int f = 0; f < frames; ++f )
	{
		m.bins( f, bins );
		inject( p, bins );
		p.Advance( f / fps );
		const bool within = p.State().TempoSettled() && std::fabs( p.State().DetectedBpm() - bpm ) <= 1.0;
		if( within && settledAt < 0.0 )
			settledAt = f / fps;
		if( settledAt >= 0.0 && !within )
			stayed = false;
	}
	finalBpm = p.State().DetectedBpm();
}
} // namespace

int runDetected()
{
	std::printf( "detected tempo: a metronome's onset train, autocorrelated\n\n" );
	struct Case
	{
		double bpm, fps;
	};
	const Case cases[] = { { 120.0, 60.0 }, { 100.0, 50.0 }, { 150.0, 60.0 }, { 120.0, 24.0 } };
	for( const Case& c : cases )
	{
		double settledAt = -1.0, finalBpm = 0.0;
		bool   stayed = true;
		detectRun( c.bpm, c.fps, 0.0, settledAt, stayed, finalBpm );
		Check( settledAt >= 0.0 && settledAt <= 6.0,
			   F( c.bpm, 0 ) + " BPM at " + F( c.fps, 0 ) + " fps: within +-1 BPM by " + F( settledAt, 2 ) + " s (allowed 6)" );
		Check( stayed, "  and stays there for the rest of 12 s (last reading " + F( finalBpm, 2 ) + ")" );
	}
	// And the row clock follows it: with Tempo Source Detected the tracker's
	// BPM is the detected one once settled.
	{
		PatternPlugin p;
		p.ForceSecondsClock();
		p.SetFloatParameter( PT_TEMPO_SOURCE, 1.0f );
		p.SetBeatInfo( 77.0f, 0.0f );// a host saying something else
		Synth m;
		m.kind = Synth::Metronome;
		m.bpm  = 120.0;
		float bins[ kBins ];
		for( int f = 0; f < 600; ++f )
		{
			m.bins( f, bins );
			inject( p, bins );
			p.Advance( f / 60.0 );
		}
		Check( std::fabs( p.State().Bpm() - 120.0 ) <= 1.0, "the row clock runs at the detected tempo, not the host's 77 (" +
																 F( p.State().Bpm(), 2 ) + ")" );
	}

	std::printf( "\n  negative control -- must FAIL:\n" );
	{
		double settledAt = -1.0, finalBpm = 0.0;
		bool   stayed = true;
		detectRun( 120.0, 60.0, 0.1, settledAt, stayed, finalBpm );
		Check( settledAt < 0.0, "a lag scaled by 1.1 never lands within +-1 BPM (reads " + F( finalBpm, 2 ) + ")" );
	}
	return failures == 0 ? 0 : 1;
}

//---------------------------------------------------------------------------
// --groove: the detected tempo on programme-shaped grooves, not a metronome
//---------------------------------------------------------------------------
namespace
{
/// An RBJ-cookbook biquad, direct form I. Two in series stand in for the
/// fourth-order Butterworths the release video's track used.
struct Biquad
{
	double b0 = 1, b1 = 0, b2 = 0, a1 = 0, a2 = 0, x1 = 0, x2 = 0, y1 = 0, y2 = 0;

	static Biquad make( int type, double hz, double q, double rate )
	{
		const double w = 2.0 * M_PI * hz / rate, c = std::cos( w ), alpha = std::sin( w ) / ( 2.0 * q );
		double       nb0, nb1, nb2;
		if( type == 0 )// low-pass
			nb0 = ( 1 - c ) / 2, nb1 = 1 - c, nb2 = ( 1 - c ) / 2;
		else if( type == 1 )// high-pass
			nb0 = ( 1 + c ) / 2, nb1 = -( 1 + c ), nb2 = ( 1 + c ) / 2;
		else// band-pass, 0 dB peak
			nb0 = alpha, nb1 = 0, nb2 = -alpha;
		const double a0 = 1 + alpha;
		Biquad       f;
		f.b0 = nb0 / a0, f.b1 = nb1 / a0, f.b2 = nb2 / a0, f.a1 = -2 * c / a0, f.a2 = ( 1 - alpha ) / a0;
		return f;
	}
	double step( double x )
	{
		const double y = b0 * x + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2;
		x2 = x1, x1 = x, y2 = y1, y1 = y;
		return y;
	}
};

/// A drum groove rendered as audio, so it reaches the plugin the way music
/// does: through a 2048-point FFT folded into 64 bins (the `--wav` path),
/// with the leakage, the window's smear and the frame grid's jitter that
/// the one-frame bursts of `Synth` do not have. Every sample is a pure
/// function of the arguments; the noise is an integer hash.
struct Groove
{
	enum Kind
	{
		Backbeat, ///< kick on 1 and 3, clap on 2 and 4, hats on the eighths
		KickHeavy,///< the same with the clap 12 dB and the hats 20 dB down
		SyncKick, ///< a kick on the "and" of 2 as well
		Arp,      ///< the backbeat under the video's first-cut pluck: 0,2,3,5,7 of each eight sixteenths
		House,    ///< the release video's groove: kick every beat, off-beat bass, clap, hats, ticks, pluck
		Break,    ///< kick 1, "a" of 1, "and" of 3; snare 2 and 4 with ghosts; sixteenth hats
		Count
	};
	static const char* name( int k )
	{
		static const char* const names[] = { "backbeat", "kick-heavy", "syncopated kick", "syncopated pluck", "house (the video's)", "breakbeat" };
		return names[ k ];
	}

	static constexpr double kRate = 48000.0;

	static double noise( uint32_t i, uint32_t salt ) { return jitter( static_cast< int >( i ), 7, static_cast< int >( salt ) ); }
	static double env( double t, double attack, double decay ) { return std::min( 1.0, t / attack ) * std::exp( -t / decay ); }

	static std::vector< double > kick( double amp )
	{
		std::vector< double > v( static_cast< size_t >( 0.30 * kRate ) );
		Biquad                l1 = Biquad::make( 0, 300, 0.707, kRate ), l2 = l1;
		double                phase = 0.0;
		for( size_t i = 0; i < v.size(); ++i )
		{
			const double t = i / kRate;
			phase += 2.0 * M_PI * ( 48.0 + 62.0 * std::exp( -t / 0.03 ) ) / kRate;
			v[ i ] = l2.step( l1.step( amp * env( t, 0.004, 0.09 ) * std::sin( phase ) ) );
		}
		return v;
	}
	static std::vector< double > filtered( double seconds, double attack, double decay, int type, double hz, double q,
										   double amp, uint32_t salt )
	{
		std::vector< double > v( static_cast< size_t >( seconds * kRate ) );
		Biquad                f1 = Biquad::make( type, hz, q, kRate ), f2 = f1;
		for( size_t i = 0; i < v.size(); ++i )
			v[ i ] = f2.step( f1.step( amp * env( i / kRate, attack, decay ) * noise( static_cast< uint32_t >( i ), salt ) ) );
		return v;
	}
	static std::vector< double > tone( double hz, double seconds, double attack, double decay, double amp )
	{
		std::vector< double > v( static_cast< size_t >( seconds * kRate ) );
		for( size_t i = 0; i < v.size(); ++i )
			v[ i ] = amp * env( i / kRate, attack, decay ) * std::sin( 2.0 * M_PI * hz * i / kRate );
		return v;
	}

	/// `seconds` of the groove at `bpm`, as a mono WAV the harness's FFT reads.
	/// The first bar starts at `from` and no note starts at or after `until`
	/// (a tail already sounding carries on), so a change of music can be
	/// mixed from two of these; the defaults are the whole length.
	static Wav render( int kind, double bpm, double seconds, double from = 0.0, double until = 1e300 )
	{
		struct Part
		{
			std::vector< double > sound;
			std::vector< int >    steps;
			double                gain = 1.0;
		};
		const bool   heavy = kind == KickHeavy, house = kind == House;
		const double kickAmp = house ? 0.6 : 0.9, clapAmp = house ? 0.4 : ( heavy ? 0.3 : 1.2 );
		const double hatAmp  = heavy ? 0.035 : 0.35;
		std::vector< Part > parts;
		const auto clap = filtered( 0.25, 0.003, 0.06, 2, 2450.0, 1.0, clapAmp * 1.7, 11 );
		const auto hat  = filtered( 0.08, 0.002, 0.025, 1, 7000.0, 0.707, hatAmp * 1.7, 13 );
		const auto hatOff = filtered( 0.11, 0.002, 0.05, 1, 7000.0, 0.707, hatAmp * 1.7 * ( house ? 0.77 : 0.6 ), 17 );
		const std::vector< int > eighthsOn = { 0, 4, 8, 12 }, eighthsOff = { 2, 6, 10, 14 };
		switch( kind )
		{
		case Backbeat:
		case KickHeavy:
		case Arp:
			parts.push_back( { kick( kickAmp ), { 0, 8 } } );
			parts.push_back( { clap, { 4, 12 } } );
			break;
		case SyncKick:
			parts.push_back( { kick( kickAmp ), { 0, 6, 8 } } );
			parts.push_back( { clap, { 4, 12 } } );
			break;
		case House:
			parts.push_back( { kick( kickAmp ), { 0, 4, 8, 12 } } );
			parts.push_back( { tone( 55.0, 0.2, 0.006, 0.25, 0.36 ), eighthsOff } );
			parts.push_back( { clap, { 4, 12 } } );
			parts.push_back( { filtered( 0.03, 0.002, 0.008, 1, 14000.0, 0.707, 0.34 * 1.7, 19 ), { 1, 3, 5, 7, 9, 11, 13, 15 } } );
			break;
		case Break:
			parts.push_back( { kick( kickAmp ), { 0, 3, 10 } } );
			parts.push_back( { clap, { 4, 12 } } );
			parts.push_back( { clap, { 7, 15 }, 0.3 } );
			parts.push_back( { hatOff, { 1, 3, 5, 7, 9, 11, 13, 15 } } );
			break;
		default:
			break;
		}
		parts.push_back( { hat, eighthsOn } );
		if( kind != Break )
			parts.push_back( { hatOff, eighthsOff } );
		else
			parts.push_back( { hat, eighthsOff } );

		Wav wav;
		wav.rate = kRate;
		wav.mono.assign( static_cast< size_t >( seconds * kRate ), 0.0f );
		std::vector< double > mix( wav.mono.size(), 0.0 );
		const double          sixteenth = 15.0 / bpm;
		const int             bars      = static_cast< int >( ( seconds - from ) / ( 16 * sixteenth ) ) + 1;
		auto                  put       = [ & ]( const std::vector< double >& s, double offset, double gain ) {
            const double at = from + offset;
            if( at >= until || at < 0.0 )
                return;
            const size_t i0 = static_cast< size_t >( std::llround( at * kRate ) );
            for( size_t i = 0; i < s.size() && i0 + i < mix.size(); ++i )
                mix[ i0 + i ] += gain * s[ i ];
		};
		for( int bar = 0; bar < bars; ++bar )
			for( const Part& part : parts )
				for( int s : part.steps )
					put( part.sound, ( bar * 16 + s ) * sixteenth, part.gain );
		if( kind == Arp || kind == House )
		{
			// The pluck: sines on bin centres, so each note sits in one bin.
			static const double arpHz[] = { 1875.0, 2625.0, 2250.0, 3000.0, 3375.0 };
			const std::vector< int > gate = kind == Arp ? std::vector< int >{ 0, 2, 3, 5, 7, 8, 10, 11, 13, 15 }
														: std::vector< int >{ 1, 3, 5, 7, 9, 11, 13, 15 };
			int note = 0;
			for( int bar = 0; bar < bars; ++bar )
				for( int s : gate )
					put( tone( arpHz[ note++ % 5 ], 0.15, 0.004, 0.05, kind == Arp ? 0.45 : 0.30 ), ( bar * 16 + s ) * sixteenth, 1.0 );
		}
		double peak = 1e-9;
		for( double v : mix )
			peak = std::max( peak, std::fabs( v ) );
		for( size_t i = 0; i < mix.size(); ++i )
			wav.mono[ i ] = static_cast< float >( 0.89 * mix[ i ] / peak );
		return wav;
	}
};

struct TempoRun
{
	double settledAt = -1.0;///< the first frame after which every frame reads within +-1
	double finalBpm  = 0.0;
	double share = 1.0, faster = 0.0;///< the true level's lowest share of its family's best, and double time's highest
	double worst     = 0.0;///< the largest |error| after settling
	std::vector< double > perSecond;
};

/// A WAV through the plugin's audio input, with Tempo Source = Detected and a
/// host saying something else. Reads the detected tempo on every frame.
TempoRun tempoOf( const Wav& wav, double truth, double fps, double seconds, bool legacy )
{
	PatternPlugin p;
	p.ForceSecondsClock();
	p.SetSampleRate( static_cast< unsigned int >( wav.rate ) );
	p.SetFloatParameter( PT_TEMPO_SOURCE, 1.0f );
	p.SetBeatInfo( 77.0f, 0.0f );
	p.StateForTest().debug.legacyTempo = legacy;
	TempoRun run;
	float    bins[ kBins ];
	const int frames = static_cast< int >( seconds * fps );
	int       lastWrong = -1;
	std::vector< double > readings( static_cast< size_t >( frames ) );
	for( int f = 0; f < frames; ++f )
	{
		wav.bins( ( f + 1 ) / fps, bins );
		inject( p, bins );
		p.Advance( f / fps );
		const double bpm    = p.State().TempoSettled() ? p.State().DetectedBpm() : 0.0;
		readings[ static_cast< size_t >( f ) ] = bpm;
		if( f >= static_cast< int >( 3.0 * fps ) && p.State().TempoSettled() )
			for( int i = 0; i < p.State().TempoMembers(); ++i )
			{
				// The member at the true tempo, and the one at twice it.
				const double b = p.State().TempoMemberBpm( i ), share = p.State().TempoMemberShare( i );
				if( std::fabs( b / truth - 1.0 ) < 0.02 )
					run.share = std::min( run.share, share );
				else if( std::fabs( b / truth - 2.0 ) < 0.04 )
					run.faster = std::max( run.faster, share );
			}
		if( !( std::fabs( bpm - truth ) <= 1.0 ) )
			lastWrong = f;
		if( f > 0 && std::floor( f / fps ) != std::floor( ( f - 1 ) / fps ) )
			run.perSecond.push_back( bpm );
	}
	run.finalBpm = readings.back();
	if( lastWrong < frames - 1 )
	{
		run.settledAt = ( lastWrong + 1 ) / fps;
		for( int f = lastWrong + 1; f < frames; ++f )
			run.worst = std::max( run.worst, std::fabs( readings[ static_cast< size_t >( f ) ] - truth ) );
	}
	return run;
}
} // namespace

int runGroove()
{
	std::printf( "detected tempo on grooves: audio through the plugin's input, Tempo Source = Detected, host at 77\n"
				 "(16 s each at 60 fps; settled = within +-1 BPM from then to the end; allowed 6 s)\n\n" );
	constexpr double kSeconds = 16.0, kAllowed = 6.0;
	struct Case
	{
		int    kind;
		double bpm, fps;
	};
	std::vector< Case > cases;
	const double tempos[] = { 80, 90, 100, 110, 125, 140, 150, 160, 170 };
	for( int kind : { Groove::Backbeat, Groove::KickHeavy, Groove::SyncKick, Groove::Arp } )
		for( double bpm : tempos )
			cases.push_back( { kind, bpm, 60.0 } );
	for( double bpm : { 115.0, 120.0, 125.0, 130.0, 135.0 } )
		cases.push_back( { Groove::House, bpm, 60.0 } );
	for( double fps : { 24.0, 30.0, 50.0 } )
		cases.push_back( { Groove::Backbeat, 125.0, fps } );
	cases.push_back( { Groove::House, 125.0, 30.0 } );

	double latest = 0.0, worst = 0.0, minShare = 1.0, maxFaster = 0.0;
	int    legacyFailed = 0;
	std::vector< std::string > legacyFails;
	for( const Case& c : cases )
	{
		const Wav      wav = Groove::render( c.kind, c.bpm, kSeconds );
		const TempoRun run = tempoOf( wav, c.bpm, c.fps, kSeconds, false );
		const TempoRun old = tempoOf( wav, c.bpm, c.fps, kSeconds, true );
		const bool     ok  = run.settledAt >= 0.0 && run.settledAt <= kAllowed;
		Check( ok, std::string( Groove::name( c.kind ) ) + " at " + F( c.bpm, 0 ) + " BPM, " + F( c.fps, 0 ) + " fps: reads " +
					   F( run.finalBpm, 2 ) + ", settled by " + ( run.settledAt >= 0.0 ? F( run.settledAt, 2 ) + " s" : "never" ) +
					   " (worst after " + F( run.worst, 2 ) + "; the beat's share " + F( run.share, 2 ) + ", double time's " + F( run.faster, 2 ) +
					   "; v0.1.0 read " + F( old.finalBpm, 2 ) + ")" );
		if( ok )
		{
			latest    = std::max( latest, run.settledAt );
			worst     = std::max( worst, run.worst );
			minShare  = std::min( minShare, run.share );
			maxFaster = std::max( maxFaster, run.faster );
		}
		if( !( old.settledAt >= 0.0 && old.settledAt <= kAllowed ) )
		{
			++legacyFailed;
			legacyFails.push_back( std::string( Groove::name( c.kind ) ) + " " + F( c.bpm, 0 ) + "->" + F( old.finalBpm, 1 ) );
		}
	}
	std::printf( "\n  every groove: settled by %.2f s at the latest, worst error after settling %.2f BPM\n", latest, worst );
	std::printf( "  the level margins: every true beat scored >= %.3f of its family's best, every double-time\n"
				 "  impostor <= %.3f, either side of the ratio %.2f\n", minShare, maxFaster, kTempoLevelRatio );

	// And it reaches the clock and the picture: the row clock runs at the
	// detected tempo, not the host's 77, and the header says so with a '*'.
	{
		const Wav     wav = Groove::render( Groove::House, 125.0, 8.0 );
		PatternPlugin p;
		p.ForceSecondsClock();
		p.SetSampleRate( 48000 );
		p.SetFloatParameter( PT_TEMPO_SOURCE, 1.0f );
		p.SetBeatInfo( 77.0f, 0.0f );
		float bins[ kBins ];
		for( int f = 0; f < 8 * 30; ++f )
		{
			wav.bins( ( f + 1 ) / 30.0, bins );
			inject( p, bins );
			p.Advance( f / 30.0 );
		}
		const Screen screen = p.BuildScreen();
		std::string  header;
		for( int c = 0; c < screen.cols; ++c )
			header += static_cast< char >( screen.At( c, 0 ).glyph );
		Check( std::fabs( p.State().Bpm() - 125.0 ) <= 1.0 && header.find( "BPM 125*" ) != std::string::npos,
			   "the row clock follows it (" + F( p.State().Bpm(), 2 ) + " BPM) and the header reads \"" +
				   header.substr( 0, header.find_last_not_of( ' ' ) + 1 ) + "\"" );
	}

	std::printf( "\n  measured, NOT asserted (AGENTS.md: metres this detector reads ambiguously):\n" );
	auto measure = [ & ]( int kind, double bpm ) {
		const TempoRun run = tempoOf( Groove::render( kind, bpm, kSeconds ), bpm, 60.0, kSeconds, false );
		std::printf( "       %-20s at %3.0f BPM reads %6.2f%s\n", Groove::name( kind ), bpm, run.finalBpm,
					 run.settledAt >= 0.0 && run.settledAt <= kAllowed ? "" : "  (not within +-1 by 6 s)" );
	};
	for( double bpm : tempos )
		measure( Groove::Break, bpm );
	for( double bpm : { 80.0, 90.0, 100.0, 150.0, 160.0, 170.0 } )
		measure( Groove::House, bpm );

	std::printf( "\n  negative control -- v0.1.0's detector (legacyTempo) must FAIL:\n" );
	Check( legacyFailed > 0, "v0.1.0's detector fails " + std::to_string( legacyFailed ) + " of " + std::to_string( cases.size() ) + " grooves" );
	{
		std::string list;
		for( size_t i = 0; i < legacyFails.size(); ++i )
			list += ( i ? ", " : "" ) + legacyFails[ i ];
		std::printf( "       %s\n", list.c_str() );
	}
	{
		const TempoRun old = tempoOf( Groove::render( Groove::House, 125.0, kSeconds ), 125.0, 30.0, kSeconds, true );
		Check( !( old.settledAt >= 0.0 && old.settledAt <= kAllowed ),
			   "and on the release video's groove at 125 BPM, 30 fps it reads " + F( old.finalBpm, 2 ) + ", not 125" );
	}
	return failures == 0 ? 0 : 1;
}

/// `--tempo-wav f.wav --truth N [--fps N] [--from S]`: the detected tempo of a
/// real file, once a second; with --truth, every reading from --from on must be
/// within +-1 BPM. The release video's soundtrack is the fixture verify.sh uses
/// when the backend checkout is present.
int runTempoWav( const std::string& path, double truth, double fps, double from, bool legacy )
{
	Wav         wav;
	std::string error;
	if( !wav.load( path, error ) )
	{
		std::printf( "%s\n", error.c_str() );
		return 2;
	}
	const double seconds = wav.mono.size() / wav.rate;
	const TempoRun run   = tempoOf( wav, truth > 0 ? truth : 120.0, fps, seconds, legacy );
	std::printf( "detected tempo of %s (%.1f s at %.0f Hz, %.0f fps%s), one reading a second:\n", path.c_str(), seconds, wav.rate, fps,
				 legacy ? ", v0.1.0's detector" : "" );
	int bad = 0, counted = 0;
	for( size_t i = 0; i < run.perSecond.size(); ++i )
	{
		const double t = static_cast< double >( i + 1 );
		std::printf( "%s%6.2f", i % 12 == 0 ? "\n  " : " ", run.perSecond[ i ] );
		if( truth > 0 && t >= from )
		{
			++counted;
			if( !( std::fabs( run.perSecond[ i ] - truth ) <= 1.0 ) )
				++bad;
		}
	}
	std::printf( "\n" );
	if( truth > 0 )
	{
		Check( counted > 0 && bad == 0, std::to_string( counted - bad ) + " of " + std::to_string( counted ) + " readings from " + F( from, 0 ) +
											" s within +-1 of " + F( truth, 1 ) + " BPM" );
		return failures == 0 ? 0 : 1;
	}
	return 0;
}

//---------------------------------------------------------------------------
// --redraw: Resolume draws each instant two or more times
//
// Preview, output and thumbnails, each with SetTime restating the same time.
// Two plugins are fed the same audio frame by frame on Resolume's millisecond
// clock; A is drawn once per instant and B three times, each draw exactly as
// ProcessOpenGL makes it (SetTime, TickClock, AdvanceUnlessRepeat), and
// everything the picture shows -- every cell, the rows, the meters, the
// detected tempo -- must agree on every frame. Up to v0.2.1 every draw
// stepped the tracker, and two things followed:
//   - the repeat read no change since the draw before it and became the
//     frame the onset detector's rising-edge test compared the next one
//     with, so a sound whose flux stayed up past the 50 ms refractory (an
//     attack smeared over three 50 fps frames by the FFT's window) fired
//     again, or fired early and blocked the note that should have won;
//   - a tempo the detector published on the first draw of an instant
//     re-anchored the row clock on the second, a frame early, so the cursor
//     crossed rows at other moments and notes landed a row away.
// Host tempo at 50 fps shows the first alone, Detected at 60 fps the second.
//---------------------------------------------------------------------------
namespace
{
struct RedrawResult
{
	int  frames = 0, differing = 0, firstDiff = -1;
	long notesOnce = 0, notesRepeated = 0;
};

bool sameCell( const Cell& a, const Cell& b )
{
	return a.written == b.written && a.note == b.note && a.sample == b.sample && a.volume == b.volume && a.pass == b.pass;
}

/// Everything the picture is made from.
bool samePublished( const Tracker& a, const Tracker& b )
{
	if( a.RowsElapsed() != b.RowsElapsed() || a.DetectedBpm() != b.DetectedBpm() || a.TempoLive() != b.TempoLive() ||
		a.Bpm() != b.Bpm() )
		return false;
	for( int k = 0; k < kMaxChannels; ++k )
		if( a.Vu( k ) != b.Vu( k ) )
			return false;
	for( int r = 0; r < kMaxRows; ++r )
		for( int k = 0; k < kMaxChannels; ++k )
			if( !sameCell( a.At( r, k ), b.At( r, k ) ) )
				return false;
	return true;
}

/// The notes a frame wrote: cells written now that were not, or held
/// something else, before it.
struct Cells
{
	Cell c[ kMaxRows ][ kMaxChannels ];
	void take( const Tracker& t )
	{
		for( int r = 0; r < kMaxRows; ++r )
			for( int k = 0; k < kMaxChannels; ++k )
				c[ r ][ k ] = t.At( r, k );
	}
	int written( const Tracker& t ) const
	{
		int n = 0;
		for( int r = 0; r < kMaxRows; ++r )
			for( int k = 0; k < kMaxChannels; ++k )
			{
				const Cell& now = t.At( r, k );
				n += now.written && ( !sameCell( now, c[ r ][ k ] ) || now.strength != c[ r ][ k ].strength ) ? 1 : 0;
			}
		return n;
	}
};

/// One host draw at host time `ms`, the way ProcessOpenGL makes it.
void hostDraw( PatternPlugin& p, double ms )
{
	p.SetTime( ms );
	p.AdvanceUnlessRepeat( p.TickClock() );
}

struct RedrawCase
{
	int         kind;
	double      bpm, fps;
	int         channels;
	bool        detected;///< Tempo Source Detected; otherwise Host, at the groove's own tempo
	const char* label;
};

RedrawResult redrawRun( const RedrawCase& c, const Wav& wav, double seconds, int draws, bool noGuard )
{
	const double fps = c.fps;
	PatternPlugin a, b;
	for( PatternPlugin* p : { &a, &b } )
	{
		p->ForceMillisecondsClock();
		p->SetSampleRate( static_cast< unsigned int >( wav.rate ) );
		p->SetFloatParameter( PT_TEMPO_SOURCE, c.detected ? 1.0f : 0.0f );
		p->SetFloatParameter( PT_CHANNELS, c.channels == 8 ? 1.0f : 0.0f );
		p->SetBeatInfo( c.detected ? 120.0f : static_cast< float >( c.bpm ), 0.0f );
	}
	b.debugNoRepeatGuard = noGuard;

	RedrawResult r;
	r.frames = static_cast< int >( seconds * fps );
	float bins[ kBins ];
	Cells before;
	for( int f = 0; f < r.frames; ++f )
	{
		wav.bins( ( f + 1 ) / fps, bins );
		inject( a, bins );
		inject( b, bins );
		const double ms = 499000000.0 + f * 1000.0 / fps;

		before.take( a.State() );
		hostDraw( a, ms );
		r.notesOnce += before.written( a.State() );

		before.take( b.State() );
		for( int d = 0; d < draws; ++d )
			hostDraw( b, ms );
		r.notesRepeated += before.written( b.State() );

		if( !samePublished( a.State(), b.State() ) )
		{
			++r.differing;
			if( r.firstDiff < 0 )
				r.firstDiff = f;
		}
	}
	return r;
}

const RedrawCase kRedrawCases[] = {
	{ Groove::House, 124.0, 60.0, 4, true, "the release video's house groove at 124, Detected, 60 fps, 4 channels" },
	{ Groove::Arp, 128.0, 60.0, 8, true, "the syncopated pluck at 128, Detected, 60 fps, 8 channels" },
	{ Groove::House, 124.0, 50.0, 8, false, "the house groove at 124, Host tempo, 50 fps (Resolume's), 8 channels" },
};
} // namespace

int runRedraw()
{
	std::printf( "every instant drawn three times at one host time, as Resolume draws preview, output and thumbnails:\n"
				 "the tracker must stand exactly where one draw per instant leaves it, on every frame\n"
				 "(rendered grooves through the FFT, 20 s each, host clock in milliseconds at 499,000,000 ms)\n\n" );
	constexpr double kSeconds = 20.0;
	for( const RedrawCase& c : kRedrawCases )
	{
		const Wav          wav = Groove::render( c.kind, c.bpm, kSeconds + 1.0 );
		const RedrawResult r   = redrawRun( c, wav, kSeconds, 3, false );
		Check( r.differing == 0 && r.notesOnce == r.notesRepeated && r.notesOnce > 0,
			   std::string( c.label ) + ": " + std::to_string( r.differing ) + " of " + std::to_string( r.frames ) +
				   " frames differ; notes written " + std::to_string( r.notesOnce ) + " drawn once, " +
				   std::to_string( r.notesRepeated ) + " drawn three times" );
	}

	// A clock that stops while the audio plays on: more than kMaxRepeats draws
	// in a row is a stopped clock, not a repeat, and that draw counts.
	{
		PatternPlugin p;
		p.ForceMillisecondsClock();
		manual130( p );
		const double ms = 499000000.0;
		for( int f = 0; f < 30; ++f )
		{
			injectSilence( p );
			hostDraw( p, ms + f * 1000.0 / 60.0 );
		}
		const double stopped = ms + 30 * 1000.0 / 60.0;
		for( int d = 0; d < 30; ++d )
		{
			if( d < 20 )
				injectSilence( p );
			else
				injectBurst( p, p.State().BandEdge( 1 ), p.State().BandEdge( 2 ) - 1, 1.0f );
			hostDraw( p, stopped );
		}
		Check( writtenCells( p.State(), 64, 4 ) == 1,
			   "a clock stopped for 30 draws still hears a burst that starts on the 21st (the draw after eight repeats counts): " +
				   std::to_string( writtenCells( p.State(), 64, 4 ) ) + " note" );
	}

	std::printf( "\n  negative control -- must FAIL:\n" );
	for( const int i : { 0, 2 } )
	{
		const RedrawCase&  c   = kRedrawCases[ i ];
		const Wav          wav = Groove::render( c.kind, c.bpm, kSeconds + 1.0 );
		const RedrawResult r   = redrawRun( c, wav, kSeconds, 3, true );
		Check( r.differing > 0, std::string( "every draw stepping the tracker (v0.2.1), " ) + ( c.detected ? "Detected" : "Host tempo" ) +
									" at " + F( c.fps, 0 ) + " fps, is rejected: " + std::to_string( r.differing ) + " of " +
									std::to_string( r.frames ) + " frames differ, first at " + F( r.firstDiff / c.fps, 2 ) +
									" s; notes " + std::to_string( r.notesOnce ) + " once, " + std::to_string( r.notesRepeated ) +
									" three times" );
	}
	return failures == 0 ? 0 : 1;
}

//---------------------------------------------------------------------------
// --hostclock: the plugin's own clock, as Resolume drives it
//
// Every other check forces the clock's unit. Resolume does not: the plugin
// measures it (Clock.h), runs on the real clock until four frames agree, and
// then switches to the host's time -- 499,000 s on the measured machine.
// Here SetTime is in milliseconds from 499,000,000 ms, the unit is NOT
// forced, and the first frames are paced in real time so the unit is
// measured rather than told. Up to v0.2.1 the reading stepped across the two
// clocks on the switch frame -- half a million seconds -- and the tracker
// took it as a jump: cursor and counters wherever 499,000 s put them, every
// onset floor snapped to one frame's flux, the tempo ring filled with one
// frame's value.
//---------------------------------------------------------------------------
namespace
{
constexpr double kResolumeEpochMs = 499000000.0;
constexpr int    kPacedFrames     = 12;///< real-time frames at the start: the unit is decided by the fifth

/// Drives `p` as Resolume would: frame `f` is SetTime( epoch + f / fps in
/// ms ), the clock measured, the tracker advanced. The first kPacedFrames
/// frames wait for the wall clock to reach f / fps.
struct ResolumeHost
{
	double                                fps = 60.0;
	bool                                  stepAcross = false;
	std::chrono::steady_clock::time_point start;

	double frame( PatternPlugin& p, int f )
	{
		if( f == 0 )
		{
			p.ClockForTest().debugStepAcross = stepAcross;
			start = std::chrono::steady_clock::now();
		}
		if( f < kPacedFrames )
			std::this_thread::sleep_until( start + std::chrono::duration_cast< std::chrono::steady_clock::duration >(
														 std::chrono::duration< double >( f / fps ) ) );
		p.SetTime( kResolumeEpochMs + f * 1000.0 / fps );
		const double seconds = p.TickClock();
		p.AdvanceUnlessRepeat( seconds );
		return seconds;
	}
};

struct ClockRun
{
	double  worstStep = 0.0;///< the largest |reading step - 1 / fps|, seconds
	int     rowJumps  = 0;  ///< frames whose cursor moved by more than one row
	int64_t rows = 0, expectedRows = 0, pass = -1;
	double  loopBack = 0.0;///< the reading's drop when the host loops one second back
	std::string unit;
};

ClockRun clockRun( bool stepAcross )
{
	PatternPlugin p;
	manual130( p );
	injectSilence( p );
	ResolumeHost host;
	host.stepAcross = stepAcross;
	ClockRun     r;
	const int    frames = 150;// 2.5 s
	double       last   = 0.0;
	int64_t      lastRows = 0;
	for( int f = 0; f < frames; ++f )
	{
		const double s = host.frame( p, f );
		if( f > 0 )
			r.worstStep = std::max( r.worstStep, std::fabs( ( s - last ) - 1.0 / host.fps ) );
		if( p.State().RowsElapsed() - lastRows > 1 || p.State().RowsElapsed() < lastRows )
			++r.rowJumps;
		last     = s;
		lastRows = p.State().RowsElapsed();
	}
	const double T = 6 * 2.5 / 130.0;
	r.rows         = p.State().RowsElapsed();
	r.expectedRows = static_cast< int64_t >( std::floor( ( frames - 1 ) / host.fps / T ) );
	r.pass         = p.State().Pass();
	r.unit         = p.HostClock().Unit();
	// A loop point one second back in host time.
	p.SetTime( kResolumeEpochMs + ( frames - 1 ) * 1000.0 / host.fps - 1000.0 );
	r.loopBack = last - p.TickClock();
	return r;
}

/// The --prime scenario on the real clock path: loud stationary noise from
/// the first frame. Returns the notes written in the first second.
int noiseAtStart( bool stepAcross )
{
	PatternPlugin p;
	manual130( p );
	ResolumeHost host;
	host.stepAcross = stepAcross;
	Synth noise;
	noise.kind = Synth::Noise;
	float bins[ kBins ];
	for( int f = 0; f <= 60; ++f )
	{
		noise.bins( f, bins );
		inject( p, bins );
		host.frame( p, f );
	}
	return writtenCells( p.State(), 64, 4 );
}

/// A metronome at 120 with Tempo Source Detected: the seconds after the
/// first frame at which the first tempo was published, and what it was.
void metronomeAtStart( bool stepAcross, double& firstAt, double& firstBpm, double& finalBpm )
{
	PatternPlugin p;
	p.SetFloatParameter( PT_TEMPO_SOURCE, 1.0f );
	ResolumeHost host;
	host.stepAcross = stepAcross;
	Synth m;
	m.kind = Synth::Metronome;
	m.bpm  = 120.0;
	float bins[ kBins ];
	firstAt = -1.0;
	for( int f = 0; f < 600; ++f )
	{
		m.bins( f, bins );
		inject( p, bins );
		host.frame( p, f );
		if( firstAt < 0.0 && p.State().TempoSettled() )
		{
			firstAt  = f / host.fps;
			firstBpm = p.State().DetectedBpm();
		}
	}
	finalBpm = p.State().DetectedBpm();
}
} // namespace

int runHostClock()
{
	std::printf( "the plugin's own clock as Resolume drives it: SetTime in MILLISECONDS from 499,000,000 ms, the unit NOT\n"
				 "forced, the first %d frames paced in real time (60 fps) so the unit is measured\n\n",
				 kPacedFrames );
	{
		const ClockRun r = clockRun( false );
		Check( r.unit == "milliseconds", "the unit is measured as " + r.unit );
		Check( r.worstStep <= 0.05, "every frame's reading steps by one frame, the switch from the real clock to the host's included "
									"(worst " + F( r.worstStep * 1000.0, 1 ) + " ms off 16.7; allowed 50 for the paced frames' sleep)" );
		Check( r.rowJumps == 0 && std::llabs( r.rows - r.expectedRows ) <= 1 && r.pass == 0,
			   "row 0 is where the clip started: after 2.5 s the cursor has run " + std::to_string( r.rows ) + " rows (expected " +
				   std::to_string( r.expectedRows ) + " +-1), pattern " + std::to_string( r.pass ) + " (POS 00), " +
				   std::to_string( r.rowJumps ) + " frames jumped" );
		Check( std::fabs( r.loopBack - 1.0 ) <= 1e-6, "a loop point one second back in host time reads " + F( r.loopBack, 6 ) + " s back" );
	}
	{
		const int notes = noiseAtStart( false );
		Check( notes == 0, "loud noise already playing when the clip starts writes no false note in its first second (" +
							   std::to_string( notes ) + "; --prime's claim, on the real clock path)" );
	}
	{
		double firstAt = -1.0, firstBpm = 0.0, finalBpm = 0.0;
		metronomeAtStart( false, firstAt, firstBpm, finalBpm );
		Check( firstAt >= 3.0 && std::fabs( firstBpm - 120.0 ) <= 1.0 && std::fabs( finalBpm - 120.0 ) <= 1.0,
			   "a metronome at 120: the first tempo is published at " + F( firstAt, 2 ) + " s (not before the detector's 3 s of envelope), " +
				   F( firstBpm, 2 ) + " BPM; " + F( finalBpm, 2 ) + " at 10 s" );
	}

	std::printf( "\n  negative control -- must FAIL:\n" );
	{
		const ClockRun r = clockRun( true );
		Check( r.worstStep > 1.0 || r.rowJumps > 0, "the reading stepping across the two clocks (v0.2.1) is rejected: a step of " +
														 F( r.worstStep, 1 ) + " s, " + std::to_string( r.rows ) + " rows after 2.5 s, pattern " +
														 std::to_string( r.pass ) );
	}
	return failures == 0 ? 0 : 1;
}

//---------------------------------------------------------------------------
// --send: Tempo Out's policy, against a fake Resolume. No sockets at all.
//
// The plugin is driven as a host drives it -- SetBeatInfo with the
// composition's tempo every frame, the spectrum through the buffer, Advance
// -- and then `StepTempoSend`, which is what ProcessOpenGL calls next. The
// UDP socket is swapped for `FakeResolume::sink`, so what is counted is what
// the plugin decided to send, and when.
//---------------------------------------------------------------------------
namespace
{
/// Resolume as far as Tempo Out can see it: a composition tempo a message
/// may or may not change (OSC Input on or off), reported back through
/// SetBeatInfo on the next frame -- Resolume calls it every frame.
struct FakeResolume
{
	double tempo = 100.0;///< not the metronome's: "already there" would send nothing
	bool   takes = true;
	double now   = 0.0;
	std::vector< std::pair< double, double > > received;///< (seconds, BPM)

	TempoSender::Sink sink()
	{
		return [ this ]( double bpm ) {
			received.emplace_back( now, bpm );
			if( takes )
				tempo = bpm;
			return true;
		};
	}
};

/// The audio: (until seconds, kind, bpm) segments, the last one held.
struct Segment
{
	double      until;
	Synth::Kind kind;
	double      bpm;
};

void segmentBins( const std::vector< Segment >& programme, int frame, double fps, float* bins )
{
	const double t = frame / fps;
	size_t       i = 0;
	while( i + 1 < programme.size() && t >= programme[ i ].until )
		++i;
	Synth s;
	s.kind = programme[ i ].kind;
	s.bpm  = programme[ i ].bpm;
	s.fps  = fps;
	s.bins( frame, bins );
}

/// The flag after the header's BPM: '*', '?' or ' '.
char headerFlag( const PatternPlugin& p )
{
	const Screen s = p.BuildScreen();
	std::string  row;
	for( int c = 0; c < s.cols; ++c )
		row += static_cast< char >( s.At( c, 0 ).glyph );
	const size_t at = row.find( "BPM " );
	return at == std::string::npos ? '#' : row[ at + 7 ];
}

std::string rowText( const PatternPlugin& p, int r )
{
	const Screen s = p.BuildScreen();
	std::string  row;
	for( int c = 0; c < s.cols; ++c )
		row += static_cast< char >( s.At( c, r ).glyph );
	while( !row.empty() && row.back() == ' ' )
		row.pop_back();
	return row;
}

struct SendRun
{
	std::vector< std::pair< double, double > > received;
	TempoSender::State                         state = TempoSender::State::Off;
	double                                     resolume = 0.0;///< the fake composition tempo at the end
};

using BinsAt = std::function< void( int frame, double fps, float* bins ) >;

/// `seconds` of audio at `fps` through one plugin with Send Tempo on.
/// `setUp` runs before the first frame, `during( t, plugin, resolume )` before
/// every frame.
SendRun sendRun( const BinsAt& audio, double fps, double seconds, const std::function< void( PatternPlugin& ) >& setUp,
				 const std::function< void( double, PatternPlugin&, FakeResolume& ) >& during = {} )
{
	FakeResolume     resolume;
	PatternPlugin    p;
	p.ForceSecondsClock();
	p.tempoSinkForTest = resolume.sink();
	p.SetFloatParameter( PT_SEND_TEMPO, 1.0f );
	if( setUp )
		setUp( p );
	float     bins[ kBins ];
	const int frames = static_cast< int >( seconds * fps );
	for( int f = 0; f < frames; ++f )
	{
		const double t = f / fps;
		if( during )
			during( t, p, resolume );
		p.SetBeatInfo( static_cast< float >( resolume.tempo ), 0.0f );
		audio( f, fps, bins );
		inject( p, bins );
		p.Advance( t );
		resolume.now = t;
		p.StepTempoSend( t );
	}
	SendRun run;
	run.received = resolume.received;
	run.state    = p.Sender().GetState();
	run.resolume = resolume.tempo;
	return run;
}

/// The same at 60 fps from synthetic spectra.
SendRun sendRun( const std::vector< Segment >& programme, double seconds, const std::function< void( PatternPlugin& ) >& setUp,
				 const std::function< void( double, PatternPlugin&, FakeResolume& ) >& during = {} )
{
	return sendRun( [ &programme ]( int f, double fps, float* bins ) { segmentBins( programme, f, fps, bins ); }, 60.0, seconds,
					setUp, during );
}

/// The same from a WAV through the harness's FFT.
SendRun sendRun( const Wav& wav, double fps, double seconds, const std::function< void( PatternPlugin& ) >& setUp )
{
	return sendRun( [ &wav ]( int f, double rate, float* bins ) { wav.bins( ( f + 1 ) / rate, bins ); }, fps, seconds,
					[ &wav, &setUp ]( PatternPlugin& p ) {
						p.SetSampleRate( static_cast< unsigned int >( wav.rate ) );
						if( setUp )
							setUp( p );
					} );
}

/// Steady noise rendered as audio: `salt` seeds it, `type` filters it
/// (0 low-pass 2 kHz, 1 high-pass 300 Hz, 2 band-pass 1 kHz).
Wav noiseWav( uint32_t salt, int type, double seconds )
{
	Wav w;
	w.rate       = Groove::kRate;
	const auto v = Groove::filtered( seconds, 0.001, 1e9, type, type == 0 ? 2000.0 : ( type == 1 ? 300.0 : 1000.0 ), 0.707, 0.3, salt );
	w.mono.assign( v.begin(), v.end() );
	return w;
}

std::string listSends( const std::vector< std::pair< double, double > >& r )
{
	std::string out;
	for( const auto& s : r )
		out += ( out.empty() ? "" : ", " ) + F( s.second, 1 ) + " at " + F( s.first, 2 ) + " s";
	return out.empty() ? "none" : out;
}

/// Two instances in one process, each with its own audio and set-up, sharing
/// one fake Resolume; A runs first in every frame, as the first clip would.
struct PairRun
{
	std::vector< std::pair< double, double > > fromA, fromB;
	TempoSender::State                         a = TempoSender::State::Off, b = TempoSender::State::Off;
	double                                     resolume = 0.0;
};

PairRun pairRun( const BinsAt& audioA, const BinsAt& audioB, double seconds, const std::function< void( PatternPlugin& ) >& setUpA,
				 const std::function< void( PatternPlugin& ) >& setUpB )
{
	FakeResolume res;
	PairRun      run;
	auto         a = std::make_unique< PatternPlugin >(), b = std::make_unique< PatternPlugin >();
	a->tempoSinkForTest = [ & ]( double bpm ) { run.fromA.emplace_back( res.now, bpm ); res.tempo = bpm; return true; };
	b->tempoSinkForTest = [ & ]( double bpm ) { run.fromB.emplace_back( res.now, bpm ); res.tempo = bpm; return true; };
	for( PatternPlugin* p : { a.get(), b.get() } )
	{
		p->ForceSecondsClock();
		p->SetFloatParameter( PT_SEND_TEMPO, 1.0f );
	}
	if( setUpA )
		setUpA( *a );
	if( setUpB )
		setUpB( *b );
	float     bins[ kBins ];
	const int frames = static_cast< int >( seconds * 60.0 );
	for( int f = 0; f < frames; ++f )
	{
		const double t = f / 60.0;
		res.now        = t;
		for( PatternPlugin* p : { a.get(), b.get() } )
		{
			p->SetBeatInfo( static_cast< float >( res.tempo ), 0.0f );
			( p == a.get() ? audioA : audioB )( f, 60.0, bins );
			inject( *p, bins );
			p->Advance( t );
			p->StepTempoSend( t );
		}
	}
	run.a        = a->Sender().GetState();
	run.b        = b->Sender().GetState();
	run.resolume = res.tempo;
	return run;
}

BinsAt programmeOf( const std::vector< Segment >& programme )
{
	return [ programme ]( int f, double fps, float* bins ) { segmentBins( programme, f, fps, bins ); };
}

/// Two renders laid over each other with gains that follow time: a change of
/// music in a DJ's terms (a cut, a gap, a crossfade).
Wav mixed( const Wav& a, const Wav& b, const std::function< double( double ) >& gainA, const std::function< double( double ) >& gainB )
{
	Wav out;
	out.rate = a.rate;
	out.mono.assign( std::max( a.mono.size(), b.mono.size() ), 0.0f );
	for( size_t i = 0; i < out.mono.size(); ++i )
	{
		const double t = i / a.rate;
		double       v = 0.0;
		if( i < a.mono.size() )
			v += gainA( t ) * a.mono[ i ];
		if( i < b.mono.size() )
			v += gainB( t ) * b.mono[ i ];
		out.mono[ i ] = static_cast< float >( v );
	}
	return out;
}

/// v0.2.1's checks each name the v0.2.0 rule they replace as their negative
/// control; this is all of them at once, for the record.
void v020Rules( PatternPlugin& p )
{
	p.StateForTest().debug.noFastRelock  = true;
	p.StateForTest().debug.averageThree  = true;
	p.StateForTest().debug.staleRevival  = true;
	p.SenderForTest().debug.keepOwnership = true;
	p.SenderForTest().debug.lastSentOnly  = true;
	p.debugSenderOnlyStatus               = true;
}

const char* stateName( TempoSender::State s )
{
	switch( s )
	{
	case TempoSender::State::Off: return "Off";
	case TempoSender::State::Waiting: return "Waiting";
	case TempoSender::State::Sent: return "Sent";
	case TempoSender::State::Taken: return "Taken";
	case TempoSender::State::NotTaken: return "NotTaken";
	case TempoSender::State::Failed: return "Failed";
	case TempoSender::State::NotOwner: return "NotOwner";
	case TempoSender::State::Overridden: return "Overridden";
	}
	return "?";
}
} // namespace

int runSend()
{
	std::printf( "Tempo Out: what the plugin sends to Resolume, and when -- against a fake Resolume, no sockets\n"
				 "(60 fps; the fake's tempo starts at 100 and is reported back through SetBeatInfo every frame)\n\n" );
	const std::vector< Segment > steady120 = { { 1e9, Synth::Metronome, 120.0 } };

	// A steady tempo is sent once, and only once it is detected.
	double firstValue = 0.0;
	{
		const SendRun r = sendRun( steady120, 60.0, {} );
		if( !r.received.empty() )
			firstValue = r.received[ 0 ].second;
		const bool    one = r.received.size() == 1;
		Check( one && r.received[ 0 ].first >= 5.5 && r.received[ 0 ].first <= 7.0 &&
				   std::fabs( r.received[ 0 ].second - 120.0 ) <= 0.5,
			   "a metronome at 120 for 60 s: ONE send, once confirmed (three readings, about 6 s), within 0.5 of 120 (" +
				   listSends( r.received ) + ")" );
		Check( r.state == TempoSender::State::Taken && one && r.resolume == r.received[ 0 ].second,
			   std::string( "  and Resolume took it: state " ) + stateName( r.state ) + ", the composition at " + F( r.resolume, 1 ) );
		Check( one && r.received[ 0 ].second == std::round( r.received[ 0 ].second * 10.0 ) / 10.0,
			   "  the value is rounded to 0.1 BPM" );
	}

	// Resolume already there: nothing to say. (The same run, so the same
	// reading; the composition starts at the value the run above sent.)
	{
		const SendRun r = sendRun( steady120, 30.0, {}, [ & ]( double t, PatternPlugin&, FakeResolume& res ) {
			if( t == 0.0 )
				res.tempo = firstValue;
		} );
		Check( firstValue > 0.0 && r.received.empty() && r.state == TempoSender::State::Taken,
			   std::string( "Resolume already at " ) + F( firstValue, 1 ) + ": nothing sent (" + listSends( r.received ) +
				   "), state " + stateName( r.state ) );
	}

	// A change of tempo is one more send, after the detector has it.
	{
		const SendRun r = sendRun( { { 20.0, Synth::Metronome, 120.0 }, { 1e9, Synth::Metronome, 140.0 } }, 45.0, {} );
		const bool    two = r.received.size() == 2;
		Check( two && std::fabs( r.received[ 0 ].second - 120.0 ) <= 0.5 && r.received[ 1 ].first >= 20.0 &&
				   r.received[ 1 ].first <= 30.0 && std::fabs( r.received[ 1 ].second - 140.0 ) <= 1.0,
			   "120 for 20 s, then 140: TWO sends, the second within 10 s of the change (" + listSends( r.received ) + ")" );
	}

	// OSC Input off: the message goes four times, two seconds apart, then it
	// gives up and says so.
	{
		const SendRun r = sendRun( steady120, 30.0, {}, []( double t, PatternPlugin&, FakeResolume& res ) {
			if( t == 0.0 )
				res.takes = false;
		} );
		bool spaced = r.received.size() == 1 + static_cast< size_t >( TempoSender::kMaxResends );
		for( size_t i = 1; spaced && i < r.received.size(); ++i )
			spaced = r.received[ i ].first - r.received[ i - 1 ].first >= TempoSender::kAckSeconds - 1e-9 &&
					 r.received[ i ].second == r.received[ 0 ].second;
		Check( spaced && r.state == TempoSender::State::NotTaken,
			   std::string( "Resolume never takes it: 1 + 3 sends, 2 s apart, then NOT TAKEN (" ) + listSends( r.received ) +
				   "; state " + stateName( r.state ) + ")" );
	}

	// It does not fight an operator: once taken, a hand on Resolume's tempo
	// stays until the detected tempo moves.
	{
		const SendRun r = sendRun( steady120, 40.0, {}, []( double t, PatternPlugin&, FakeResolume& res ) {
			if( std::fabs( t - 20.0 ) < 1e-9 )
				res.tempo = 128.0;
		} );
		Check( r.received.size() == 1 && r.resolume == 128.0,
			   "the operator sets 128 at 20 s: no send fights it (" + listSends( r.received ) + "; Resolume at " + F( r.resolume, 1 ) + ")" );
	}

	// When Lost. Hold sends nothing new; Default sends Default BPM before the
	// lock and when the music stops.
	const std::vector< Segment > thenSilence = { { 15.0, Synth::Metronome, 140.0 }, { 1e9, Synth::Silence, 0.0 } };
	{
		char   flagLive = '#', flagLost = '#';
		double target   = -1.0;
		const SendRun r = sendRun( thenSilence, 30.0, []( PatternPlugin& p ) { p.SetFloatParameter( PT_TEMPO_SOURCE, 1.0f ); },
								   [ & ]( double t, PatternPlugin& p, FakeResolume& ) {
			if( std::fabs( t - 14.5 ) < 1e-9 )
				flagLive = headerFlag( p );
			if( std::fabs( t - 29.0 ) < 1e-9 )
			{
				flagLost = headerFlag( p );
				target   = p.State().TempoTarget();
			}
		} );
		Check( r.received.size() == 1 && std::fabs( r.received[ 0 ].second - 140.0 ) <= 1.0,
			   "When Lost = Hold, 140 then silence: one send, nothing when it stops (" + listSends( r.received ) + ")" );
		Check( flagLive == '*' && flagLost == '?' && target == 0.0 && std::fabs( r.resolume - 140.0 ) <= 1.0,
			   std::string( "  the header says " ) + flagLive + " while live and " + flagLost + " when lost; nothing to send (" +
				   F( target, 1 ) + "), Resolume keeps " + F( r.resolume, 1 ) );
	}
	{
		const SendRun r = sendRun( thenSilence, 30.0, []( PatternPlugin& p ) {
			p.SetFloatParameter( PT_WHEN_LOST, 1.0f );
			p.SetFloatParameter( PT_DEFAULT_BPM, 100.0f );
		}, []( double t, PatternPlugin&, FakeResolume& res ) {
			if( t == 0.0 )
				res.tempo = 90.0;
		} );
		const bool three = r.received.size() == 3;
		// The last frame with sound is 14.983 s; lost is more than 2 s after it.
		Check( three && r.received[ 0 ].second == 100.0 && r.received[ 0 ].first == 0.0 &&
				   std::fabs( r.received[ 1 ].second - 140.0 ) <= 1.0 && r.received[ 1 ].first <= 7.0 &&
				   r.received[ 2 ].second == 100.0 && r.received[ 2 ].first > 15.0 - 1.0 / 60.0 + kTempoSilenceSeconds - 1e-9 &&
				   r.received[ 2 ].first <= 15.0 + kTempoSilenceSeconds + 1.0,
			   "When Lost = Default (100): 100 at once, 140 at the lock, 100 two seconds into the silence (" +
				   listSends( r.received ) + ")" );
	}

	// Lost by staleness: a beat that turns into noise keeps sounding, so only
	// the detector's silence on the matter can say so -- and a beat coming
	// back ends it.
	{
		PatternPlugin p;
		p.ForceSecondsClock();
		p.SetFloatParameter( PT_TEMPO_SOURCE, 1.0f );
		const std::vector< Segment > programme = { { 12.0, Synth::Metronome, 120.0 }, { 36.0, Synth::Noise, 0.0 },
												   { 1e9, Synth::Metronome, 120.0 } };
		float  bins[ kBins ];
		double lostAt = -1.0, liveAgainAt = -1.0;
		bool   liveBefore = false;
		for( int f = 0; f < 48 * 60; ++f )
		{
			const double t = f / 60.0;
			segmentBins( programme, f, 60.0, bins );
			inject( p, bins );
			p.Advance( t );
			if( t > 11.0 && t < 12.0 )
				liveBefore = p.State().TempoLive();
			if( lostAt < 0.0 && t >= 12.0 && p.State().TempoLost() )
				lostAt = t;
			if( liveAgainAt < 0.0 && t >= 36.0 && p.State().TempoLive() )
				liveAgainAt = t;
		}
		Check( liveBefore && lostAt > 12.0 && lostAt <= 12.0 + 6.0 + kTempoLostSeconds + 1.0,
			   "a beat, then noise from 12 s: lost at " + F( lostAt, 2 ) + " s (no confirmation for " + F( kTempoLostSeconds, 0 ) +
				   " s; the window holds beats for up to 6)" );
		Check( liveAgainAt >= 36.0 && liveAgainAt <= 44.0, "  and the beat back at 36 s is live again at " + F( liveAgainAt, 2 ) + " s" );
	}

	// Music: the release video's groove at 125, at the video's 30 fps.
	{
		const Wav     wav = Groove::render( Groove::House, 125.0, 20.0 );
		const SendRun r   = sendRun( wav, 30.0, 20.0, {} );
		Check( r.received.size() == 1 && std::fabs( r.received[ 0 ].second - 125.0 ) <= 0.5 && r.received[ 0 ].first <= 7.0,
			   "the release video's house groove at 125, 30 fps, rendered as audio: one send by 7 s, within 0.5 (" +
				   listSends( r.received ) + ")" );
	}

	// Noise publishes tempos; Tempo Out must not send them. Steady noise as
	// audio, twelve seeds x three filters x two frame rates, 60 s each.
	auto noiseSends = []( bool unconfirmed, std::string& worst ) {
		size_t total = 0, most = 0;
		for( uint32_t salt = 1; salt <= 12; ++salt )
			for( int type : { 0, 1, 2 } )
			{
				const Wav w = noiseWav( salt, type, 60.0 );
				for( double fps : { 30.0, 60.0 } )
				{
					const SendRun r = sendRun( w, fps, 60.0, [ unconfirmed ]( PatternPlugin& p ) {
						p.StateForTest().debug.unconfirmedTempo = unconfirmed;
					} );
					total += r.received.size();
					if( r.received.size() > most )
					{
						most  = r.received.size();
						worst = "seed " + std::to_string( salt ) + ", filter " + std::to_string( type ) + ", " + F( fps, 0 ) +
								" fps: " + listSends( r.received );
					}
				}
			}
		return total;
	};
	{
		std::string worst;
		const size_t sent = noiseSends( false, worst );
		Check( sent == 0, "72 runs of 60 s of steady noise as audio: " + std::to_string( sent ) + " sends" +
							  ( sent ? " (worst: " + worst + ")" : std::string() ) );
	}

	// Off is off.
	{
		const SendRun r = sendRun( steady120, 20.0, []( PatternPlugin& p ) { p.SetFloatParameter( PT_SEND_TEMPO, 0.0f ); } );
		Check( r.received.empty() && r.state == TempoSender::State::Off && TempoSender::Owner() == 0,
			   std::string( "Send Tempo off: nothing sent, state " ) + stateName( r.state ) + ", no owner" );
	}

	// One sender per process.
	{
		FakeResolume                     resolume;
		auto                             a = std::make_unique< PatternPlugin >();
		auto                             b = std::make_unique< PatternPlugin >();
		std::vector< PatternPlugin* >    both = { a.get(), b.get() };
		std::vector< std::pair< double, double > > fromA, fromB;
		a->tempoSinkForTest = [ & ]( double bpm ) { fromA.emplace_back( resolume.now, bpm ); resolume.tempo = bpm; return true; };
		b->tempoSinkForTest = [ & ]( double bpm ) { fromB.emplace_back( resolume.now, bpm ); resolume.tempo = bpm; return true; };
		for( PatternPlugin* p : both )
		{
			p->ForceSecondsClock();
			p->SetFloatParameter( PT_SEND_TEMPO, 1.0f );
		}
		Synth m;
		m.kind = Synth::Metronome;
		m.bpm  = 120.0;
		float bins[ kBins ];
		auto  frame = [ & ]( int f, bool stepA ) {
			const double t = f / 60.0;
			resolume.now   = t;
			m.bins( f, bins );
			for( PatternPlugin* p : both )
			{
				if( p == a.get() && !stepA )
					continue;
				p->SetBeatInfo( static_cast< float >( resolume.tempo ), 0.0f );
				inject( *p, bins );
				p->Advance( t );
				p->StepTempoSend( t );
			}
		};
		for( int f = 0; f < 600; ++f )
			frame( f, true );
		Check( fromA.size() + fromB.size() == 1 &&
				   ( a->Sender().GetState() == TempoSender::State::NotOwner ) != ( b->Sender().GetState() == TempoSender::State::NotOwner ),
			   "two instances with Send Tempo on: one send between them, and one of them stands aside (A: " +
				   listSends( fromA ) + "; B: " + listSends( fromB ) + ")" );
		// A's clip stops: no more frames from it. After two seconds B takes over.
		double takenAt = -1.0;
		for( int f = 600; f < 900; ++f )
		{
			frame( f, false );
			if( takenAt < 0.0 && b->Sender().GetState() != TempoSender::State::NotOwner )
				takenAt = f / 60.0;
		}
		Check( takenAt >= 10.0 + TempoSender::kOwnerTimeout && takenAt <= 10.0 + TempoSender::kOwnerTimeout + 0.1,
			   "  the owner's clip stops at 10 s: the other takes over at " + F( takenAt, 2 ) + " s" );
		// And an owner that is destroyed lets go at once.
		b.reset();
		Check( TempoSender::Owner() == 0, "  a destroyed owner lets go at once" );
	}

	// ---- v0.2.1 (issue #5, "slow to follow, sometimes sends nothing") ----
	std::printf( "\n  v0.2.1:\n" );

	// A steady groove is sent once. At 30 fps a backbeat at 128 reads 127.7
	// and 128.4 by turns, and v0.2.0's mean of three crossed the 0.5 BPM
	// line every few seconds.
	const Wav backbeat128 = Groove::render( Groove::Backbeat, 128.0, 60.0 );
	auto steady128 = [ & ]( bool averageThree ) {
		return sendRun( backbeat128, 30.0, 60.0, [ averageThree ]( PatternPlugin& p ) { p.StateForTest().debug.averageThree = averageThree; } );
	};
	{
		const SendRun r = steady128( false );
		Check( r.received.size() == 1 && std::fabs( r.received[ 0 ].second - 128.0 ) <= 0.5,
			   "a backbeat at 128, 30 fps, 60 s: ONE send (" + listSends( r.received ) + ")" );
	}

	// The job goes to whoever has something to say. A hears nothing it can
	// confirm, B hears a beat: B sends, whichever ran first.
	const std::vector< Segment > silence = { { 1e9, Synth::Silence, 0.0 } };
	const std::vector< Segment > beat128 = { { 1e9, Synth::Metronome, 128.0 } };
	auto handOver = [ & ]( bool keepOwnership ) {
		const auto keep = [ keepOwnership ]( PatternPlugin& p ) { p.SenderForTest().debug.keepOwnership = keepOwnership; };
		PairRun quiet = pairRun( programmeOf( silence ), programmeOf( beat128 ), 20.0, keep, keep );
		// A sends, then its music stops (its clip still runs); B has a beat.
		PairRun stops = pairRun( programmeOf( { { 15.0, Synth::Metronome, 120.0 }, { 1e9, Synth::Silence, 0.0 } } ),
								 programmeOf( beat128 ), 30.0, keep, keep );
		// A sends Default BPM (When Lost = Default, nothing heard); B has a beat.
		PairRun fallback = pairRun( programmeOf( silence ), programmeOf( beat128 ), 20.0,
									[ & ]( PatternPlugin& p ) {
										keep( p );
										p.SetFloatParameter( PT_WHEN_LOST, 1.0f );
										p.SetFloatParameter( PT_DEFAULT_BPM, 110.0f );
									},
									keep );
		return std::vector< PairRun >{ quiet, stops, fallback };
	};
	auto sentB = []( const PairRun& r ) { return !r.fromB.empty() && std::fabs( r.fromB.back().second - 128.0 ) <= 0.5 && std::fabs( r.resolume - 128.0 ) <= 0.5; };
	{
		const auto runs = handOver( false );
		Check( runs[ 0 ].fromA.empty() && sentB( runs[ 0 ] ) && runs[ 0 ].a == TempoSender::State::Waiting,
			   std::string( "two instances, A (first to run) hears silence, B a beat at 128: B sends (A: " ) + listSends( runs[ 0 ].fromA ) +
				   ", " + stateName( runs[ 0 ].a ) + "; B: " + listSends( runs[ 0 ].fromB ) + ")" );
		Check( runs[ 1 ].fromA.size() == 1 && sentB( runs[ 1 ] ) && runs[ 1 ].fromB.front().first >= 15.0 &&
				   runs[ 1 ].fromB.front().first <= 15.0 + kTempoSilenceSeconds + 1.0,
			   "  A sends 120, its music stops at 15 s, B takes over within " + F( kTempoSilenceSeconds + 1.0, 0 ) + " s (A: " +
				   listSends( runs[ 1 ].fromA ) + "; B: " + listSends( runs[ 1 ].fromB ) + ")" );
		Check( runs[ 2 ].fromA.size() == 1 && runs[ 2 ].fromA.front().second == 110.0 && sentB( runs[ 2 ] ) &&
				   runs[ 2 ].a == TempoSender::State::NotOwner,
			   "  A sends only Default BPM (110), B confirms 128: B's detected tempo wins (A: " + listSends( runs[ 2 ].fromA ) + "; B: " +
				   listSends( runs[ 2 ].fromB ) + ")" );
	}

	// The status row says HOLD when what is playing has no confirmed tempo,
	// whatever Tempo Source is (here Host, where the header shows no `?`).
	// A beat for 20 s, then something nothing confirms.
	const std::vector< Segment > beatThenNoise = { { 20.0, Synth::Metronome, 124.0 }, { 1e9, Synth::Noise, 0.0 } };
	struct StatusRows
	{
		std::string before, during;///< the row at 3 s (nothing confirmed yet) and at 18 s (locked)
		double      lastOk   = -1.0;///< after 20 s: the last frame the row said "<value> OK" with no `?`
		double      holdFrom = -1.0;///< after 20 s: HOLD from here to the end, or -1
	};
	auto statusRows = [ & ]( bool senderOnly, int whenLost ) {
		StatusRows out;
		sendRun( beatThenNoise, 45.0,
				 [ senderOnly, whenLost ]( PatternPlugin& p ) {
					 // v0.2.0's row came from a sender that also kept the job, and
					 // so its last state, with nothing to send.
					 p.debugSenderOnlyStatus                = senderOnly;
					 p.SenderForTest().debug.keepOwnership = senderOnly;
					 p.SetFloatParameter( PT_WHEN_LOST, static_cast< float >( whenLost ) );
				 },
				 [ & ]( double t, PatternPlugin& p, FakeResolume& ) {
					 if( t <= 1.0 / 60.0 )
						 return;// the row is the frame before's
					 const std::string row = rowText( p, 1 );
					 if( std::fabs( t - 3.0 ) < 1e-9 )
						 out.before = row;
					 if( std::fabs( t - 18.0 ) < 1e-9 )
						 out.during = row;
					 if( t <= 20.0 )
						 return;
					 const bool ok = row.size() > 3 && row.compare( row.size() - 3, 3, " OK" ) == 0 && row.find( '?' ) == std::string::npos;
					 if( ok )
						 out.lastOk = t;
					 if( row == "OSC 7000 HOLD" )
					 {
						 if( out.holdFrom < 0.0 )
							 out.holdFrom = t;
					 }
					 else
						 out.holdFrom = -1.0;
				 } );
		return out;
	};
	auto lockedRow = []( const std::string& row ) {
		return row.rfind( "OSC 7000 124.", 0 ) == 0 && row.size() == 17 && row.compare( 14, 3, " OK" ) == 0;
	};
	{
		const StatusRows h = statusRows( false, 0 );
		Check( h.before == "OSC 7000 HOLD" && lockedRow( h.during ) && h.holdFrom > 20.0 && h.holdFrom <= 28.0 && h.lastOk < h.holdFrom,
			   "Hold, Tempo Source Host, a beat at 124 then noise from 20 s: the row reads \"" + h.before + "\" before the lock, \"" +
				   h.during + "\" at 18 s, and \"OSC 7000 HOLD\" from " + F( h.holdFrom, 2 ) + " s to the end (OK last at " +
				   F( h.lastOk, 2 ) + " s)" );
		const StatusRows d = statusRows( false, 1 );
		Check( d.before == "OSC 7000 120.0? OK" && lockedRow( d.during ) && d.lastOk > 20.0 && d.lastOk <= 28.0,
			   "  When Lost = Default: \"" + d.before + "\" before the lock (Default BPM, marked ?), \"" + d.during +
				   "\" at 18 s, no plain OK after " + F( d.lastOk, 2 ) + " s" );
	}

	// A confirmation from before a silence does not come back with the
	// sound: When Lost = Default sends Default BPM in the silence and then
	// the new tempo, never the old one again.
	const std::vector< Segment > gapThen128 = { { 30.0, Synth::Metronome, 124.0 }, { 33.0, Synth::Silence, 0.0 }, { 1e9, Synth::Metronome, 128.0 } };
	auto afterGap = [ & ]( bool staleRevival ) {
		return sendRun( gapThen128, 50.0, [ staleRevival ]( PatternPlugin& p ) {
			p.StateForTest().debug.staleRevival = staleRevival;
			p.SetFloatParameter( PT_WHEN_LOST, 1.0f );
		} );
	};
	auto oldAgain = []( const SendRun& r ) {
		int n = 0;
		for( const auto& s : r.received )
			n += s.first >= 30.0 && std::fabs( s.second - 124.0 ) <= 0.5;
		return n;
	};
	{
		const SendRun r = afterGap( false );
		Check( oldAgain( r ) == 0 && !r.received.empty() && std::fabs( r.received.back().second - 128.0 ) <= 0.5,
			   "When Lost = Default, 124, three seconds of silence at 30 s, then 128: 124 is not sent again (" + listSends( r.received ) + ")" );
	}

	// Compared with Resolume's tempo as well as the last value sent: after
	// NOT TAKEN, a new value 0.5 from what Resolume has goes out even though
	// it is within 0.5 of the value that never arrived.
	const std::vector< Segment > nudged = { { 20.0, Synth::Metronome, 120.0 }, { 1e9, Synth::Metronome, 120.4 } };
	auto notTakenThenOn = [ & ]( bool lastSentOnly ) {
		return sendRun( nudged, 40.0, [ lastSentOnly ]( PatternPlugin& p ) { p.SenderForTest().debug.lastSentOnly = lastSentOnly; },
						[]( double t, PatternPlugin&, FakeResolume& res ) {
							if( t == 0.0 )
								res.takes = false;
							if( std::fabs( t - 20.0 ) < 1e-9 )
								res.takes = true;// OSC Input switched on
						} );
	};
	{
		const SendRun r = notTakenThenOn( false );
		Check( std::fabs( r.resolume - 120.0 ) <= 0.5,
			   "NOT TAKEN until OSC Input goes on at 20 s, the tempo then moves 0.4: Resolume gets it (" + listSends( r.received ) +
				   "; Resolume at " + F( r.resolume, 1 ) + ")" );
	}

	// The operator rule wins over that comparison: a tempo set by hand during
	// a break stays when the same beat comes back, and the row says so.
	const std::vector< Segment > breakThenSame = { { 15.0, Synth::Metronome, 120.0 }, { 20.0, Synth::Silence, 0.0 }, { 1e9, Synth::Metronome, 120.0 } };
	auto handInBreak = [ & ]( bool ignoreHand, std::string& row ) {
		return sendRun( breakThenSame, 40.0, [ ignoreHand ]( PatternPlugin& p ) { p.SenderForTest().debug.ignoreHand = ignoreHand; },
						[ & ]( double t, PatternPlugin& p, FakeResolume& res ) {
							if( std::fabs( t - 18.0 ) < 1e-9 )
								res.tempo = 126.0;
							if( std::fabs( t - 39.0 ) < 1e-9 )
								row = rowText( p, 1 );
						} );
	};
	{
		std::string   row;
		const SendRun r = handInBreak( false, row );
		Check( r.received.size() == 1 && r.resolume == 126.0 && row == "OSC 7000 120.0 OVERRIDDEN",
			   "120 sent, the operator sets 126 in a break at 18 s, the same beat comes back at 20 s: no send (" + listSends( r.received ) +
				   "; Resolume at " + F( r.resolume, 1 ) + "; row \"" + row + "\")" );
	}

	std::printf( "\n  negative controls -- must FAIL:\n" );
	{
		const SendRun r = sendRun( steady120, 60.0, []( PatternPlugin& p ) { p.SenderForTest().debug.noHysteresis = true; } );
		Check( r.received.size() >= 10, "with no hysteresis the steady 120 is sent " + std::to_string( r.received.size() ) +
											" times in 60 s, where the check above allows ONE" );
	}
	{
		std::string worst;
		const size_t sent = noiseSends( true, worst );
		Check( sent > 0, "trusting every publication (unconfirmedTempo), the same noise sends " + std::to_string( sent ) +
							 " tempos (most in one run -- " + worst + ")" );
	}
	{
		const SendRun r = steady128( true );
		Check( r.received.size() > 1, "v0.2.0's mean of three (averageThree): the backbeat at 128, 30 fps, is sent " +
										  std::to_string( r.received.size() ) + " times (" + listSends( r.received ) + ")" );
	}
	{
		const auto runs = handOver( true );
		Check( !sentB( runs[ 0 ] ) && !sentB( runs[ 1 ] ) && !sentB( runs[ 2 ] ),
			   std::string( "v0.2.0's ownership (keepOwnership): B never sends -- states " ) + stateName( runs[ 0 ].b ) + ", " +
				   stateName( runs[ 1 ].b ) + ", " + stateName( runs[ 2 ].b ) + "; Resolume at " + F( runs[ 0 ].resolume, 1 ) + ", " +
				   F( runs[ 1 ].resolume, 1 ) + ", " + F( runs[ 2 ].resolume, 1 ) );
	}
	{
		const StatusRows h = statusRows( true, 0 );
		Check( !( h.holdFrom > 20.0 && h.holdFrom <= 28.0 && h.lastOk < h.holdFrom ),
			   "v0.2.0's row (debugSenderOnlyStatus): \"" + h.before + "\" before the lock, never HOLD, and the old tempo OK up to " +
				   F( h.lastOk, 2 ) + " s of 45" );
		const StatusRows d = statusRows( true, 1 );
		Check( d.before != "OSC 7000 120.0? OK",
			   "  and under Default: \"" + d.before + "\" before the lock, Default BPM shown as if it were the music's" );
	}
	{
		const SendRun r = afterGap( true );
		Check( oldAgain( r ) > 0, "v0.2.0's revival (staleRevival): 124 is sent again after the silence (" + listSends( r.received ) + ")" );
	}
	{
		const SendRun r = notTakenThenOn( true );
		Check( !( std::fabs( r.resolume - 120.0 ) <= 0.5 ),
			   "v0.2.0's comparison with the last value sent (lastSentOnly): Resolume stays at " + F( r.resolume, 1 ) + " (" +
				   listSends( r.received ) + ")" );
	}
	{
		std::string   row;
		const SendRun r = handInBreak( true, row );
		Check( r.resolume != 126.0, "ignoring the hand (ignoreHand): the beat's 120 is sent over the operator's 126 (" +
										listSends( r.received ) + "; Resolume at " + F( r.resolume, 1 ) + ")" );
	}
	return failures == 0 ? 0 : 1;
}

//---------------------------------------------------------------------------
// --follow: Tempo Out following a change of music (v0.2.1, issue #5)
//
// The release video's house groove at 124 for 30 s, then another groove --
// house at 128, backbeat at 128, syncopated kick at 140, syncopated pluck
// at 100, kick-heavy at 90 -- by a hard cut, after a 3 s gap, or through an
// 8 s crossfade; rendered as audio, at 30 and 60 fps, against the fake
// Resolume. v0.2.0 took 6 s (5..8) to send a cut and sent the values in
// between on the way.
//---------------------------------------------------------------------------
namespace
{
enum Transition
{
	Cut,
	Gap,
	Fade
};

struct ChangeCase
{
	int    kind;
	double bpm;
	int    how;
	double fps;
};

struct ChangeResult
{
	double latency = -1.0;///< the first send within +-1 BPM of the new tempo, from the change; -1 for none
	int    sends   = 0;   ///< after the change
	int    wrong   = 0;   ///< after the change, not within +-1 BPM of the new tempo
	std::vector< std::pair< double, double > > list;
};

constexpr double kChangeAt = 30.0, kGapSeconds = 3.0, kFadeSeconds = 8.0, kChangeRun = 60.0;

const char* transitionName( int how )
{
	return how == Cut ? "cut" : how == Gap ? "3 s gap" : "8 s crossfade";
}

ChangeResult changeRun( const ChangeCase& c, const std::function< void( PatternPlugin& ) >& setUp )
{
	const double startB = c.how == Gap ? kChangeAt + kGapSeconds : kChangeAt;
	const double endA   = c.how == Fade ? kChangeAt + kFadeSeconds : kChangeAt;
	const Wav    a      = Groove::render( Groove::House, 124.0, kChangeRun, 0.0, endA );
	const Wav    b      = Groove::render( c.kind, c.bpm, kChangeRun, startB );
	const Wav    w      = mixed(
        a, b,
        [ & ]( double t ) { return c.how == Fade ? std::min( 1.0, std::max( 0.0, 1.0 - ( t - kChangeAt ) / kFadeSeconds ) ) : ( t < kChangeAt ? 1.0 : 0.0 ); },
        [ & ]( double t ) { return c.how == Fade ? std::min( 1.0, std::max( 0.0, ( t - kChangeAt ) / kFadeSeconds ) ) : ( t >= startB ? 1.0 : 0.0 ); } );
	const SendRun r = sendRun( w, c.fps, kChangeRun, setUp );
	ChangeResult  out;
	const double  from = startB;// a gap is timed from the new music, a crossfade from its start
	for( const auto& s : r.received )
	{
		if( s.first < kChangeAt )
			continue;
		out.list.push_back( s );
		++out.sends;
		const bool right = std::fabs( s.second - c.bpm ) <= 1.0;
		if( right && out.latency < 0.0 )
			out.latency = s.first - from;
		out.wrong += right ? 0 : 1;
	}
	return out;
}

double median( std::vector< double > v )
{
	if( v.empty() )
		return 0.0;
	std::sort( v.begin(), v.end() );
	const size_t n = v.size();
	return n % 2 ? v[ n / 2 ] : 0.5 * ( v[ n / 2 - 1 ] + v[ n / 2 ] );
}

struct ChangeSummary
{
	std::vector< double > latency[ 3 ];///< per transition; a change never sent counts as 99
	int never = 0, wrong = 0, cutsNotOne = 0;
	double worstLatency[ 3 ] = {};
};

ChangeSummary changeSet( const std::function< void( PatternPlugin& ) >& setUp, bool print )
{
	const std::pair< int, double > targets[] = { { Groove::House, 128.0 }, { Groove::Backbeat, 128.0 }, { Groove::SyncKick, 140.0 },
												 { Groove::Arp, 100.0 },  { Groove::KickHeavy, 90.0 } };
	ChangeSummary sum;
	for( double fps : { 30.0, 60.0 } )
		for( int how : { Cut, Gap, Fade } )
			for( const auto& tg : targets )
			{
				const ChangeResult r = changeRun( { tg.first, tg.second, how, fps }, setUp );
				const double       l = r.latency < 0.0 ? 99.0 : r.latency;
				sum.latency[ how ].push_back( l );
				sum.worstLatency[ how ] = std::max( sum.worstLatency[ how ], l );
				sum.never += r.latency < 0.0;
				sum.wrong += r.wrong;
				if( how == Cut && !( r.sends == 1 && r.wrong == 0 ) )
					++sum.cutsNotOne;
				if( print )
					std::printf( "       %-20s %3.0f %-13s %2.0f fps: %s  [%s]\n", Groove::name( tg.first ), tg.second, transitionName( how ), fps,
								 r.latency < 0.0 ? " never" : ( F( r.latency, 2 ) + " s" ).c_str(), listSends( r.list ).c_str() );
			}
	return sum;
}

/// Locked on a groove for 15 s, then steady noise (the 36 noise renders, at
/// 30 and 60 fps): a send after 15 s that is not the groove's tempo is false.
size_t lockThenNoise( const std::function< void( PatternPlugin& ) >& setUp, std::string& worst )
{
	const Wav groove = Groove::render( Groove::House, 124.0, 40.0 );
	size_t    total  = 0;
	for( uint32_t salt = 1; salt <= 12; ++salt )
		for( int type : { 0, 1, 2 } )
		{
			const Wav w = mixed( groove, noiseWav( salt, type, 40.0 ), []( double t ) { return t < 15.0 ? 1.0 : 0.0; },
								 []( double t ) { return t < 15.0 ? 0.0 : 1.0; } );
			for( double fps : { 30.0, 60.0 } )
			{
				const SendRun r = sendRun( w, fps, 40.0, setUp );
				for( const auto& s : r.received )
					if( s.first >= 15.0 && !( std::fabs( s.second - 124.0 ) <= 1.0 ) )
					{
						++total;
						worst += ( worst.empty() ? "" : "; " ) + std::string( "seed " ) + std::to_string( salt ) + " filter " +
								 std::to_string( type ) + " " + F( fps, 0 ) + " fps: " + F( s.second, 1 ) + " at " + F( s.first, 2 ) + " s";
					}
			}
		}
	return total;
}
} // namespace

int runFollow()
{
	std::printf( "Tempo Out following a change: the house groove at 124 for 30 s, then another groove by a hard cut,\n"
				 "a 3 s gap or an 8 s crossfade, as audio, 30 and 60 fps, against the fake Resolume (latency from the\n"
				 "change; a gap from the new music)\n\n" );
	const ChangeSummary now = changeSet( {}, true );
	const double cutMedian  = median( now.latency[ Cut ] );
	std::printf( "\n  median (worst) latency: cut %.2f (%.2f) s, gap %.2f (%.2f) s, crossfade %.2f (%.2f) s\n\n", cutMedian,
				 now.worstLatency[ Cut ], median( now.latency[ Gap ] ), now.worstLatency[ Gap ], median( now.latency[ Fade ] ),
				 now.worstLatency[ Fade ] );
	Check( now.never == 0 && cutMedian <= 5.0, "every change is sent (" + std::to_string( now.never ) +
												   " never), and a hard cut within 5 s, median over the set (" + F( cutMedian, 2 ) + " s)" );
	Check( now.cutsNotOne == 0, "every hard cut is ONE message, at the new tempo (" + std::to_string( now.cutsNotOne ) + " of 10 not)" );
	Check( now.wrong == 0, "no send after a change is anything but the new tempo, over cuts, gaps and crossfades (" +
							   std::to_string( now.wrong ) + " wrong)" );
	{
		std::string  worst;
		const size_t bad = lockThenNoise( {}, worst );
		Check( bad == 0, "locked on 124, then 25 s of steady noise (72 runs): " + std::to_string( bad ) + " sends that are not 124" +
							 ( bad ? " (" + worst + ")" : std::string() ) );
	}

	std::printf( "\n  negative controls -- must FAIL (v0.2.0's confirmation: no fast re-lock, the mean of three):\n" );
	const auto v020 = []( PatternPlugin& p ) {
		p.StateForTest().debug.noFastRelock = true;
		p.StateForTest().debug.averageThree = true;
	};
	const ChangeSummary old = changeSet( v020, std::getenv( "PNTEST_VERBOSE" ) != nullptr );
	const double oldCut = median( old.latency[ Cut ] );
	std::printf( "       v0.2.0: median (worst) cut %.2f (%.2f) s, gap %.2f (%.2f) s, crossfade %.2f (%.2f) s\n", oldCut, old.worstLatency[ Cut ],
				 median( old.latency[ Gap ] ), old.worstLatency[ Gap ], median( old.latency[ Fade ] ), old.worstLatency[ Fade ] );
	Check( oldCut > 5.0, "a hard cut takes " + F( oldCut, 2 ) + " s, median" );
	Check( old.cutsNotOne > 0, std::to_string( old.cutsNotOne ) + " of 10 hard cuts are more than one message" );
	Check( old.wrong > 0, std::to_string( old.wrong ) + " sends after a change are not the new tempo" );
	std::printf( "\n  negative control -- must FAIL (the fast re-lock on the six-second window's thresholds, R 0.2 and 2 %%):\n" );
	{
		std::string  worst;
		const size_t bad = lockThenNoise( []( PatternPlugin& p ) { p.StateForTest().debug.laxFastRelock = true; }, worst );
		Check( bad > 0, "locked on 124, then noise: " + std::to_string( bad ) + " sends that are not 124 (" + worst.substr( 0, 160 ) + " ...)" );
	}
	return failures == 0 ? 0 : 1;
}

//---------------------------------------------------------------------------
// --osc: the bytes, through a real UDP socket on 127.0.0.1
//---------------------------------------------------------------------------
namespace
{
/// The message Resolume was measured to take as an exact BPM, written out
/// from the OSC 1.0 spec by hand rather than by calling the encoder:
/// "/composition/tempocontroller/tempo" (34 chars, 2 NULs), ",sf" (1 NUL),
/// "a" (3 NULs), then 120.0f big-endian, 0x42F00000.
std::vector< uint8_t > expected120()
{
	std::vector< uint8_t > out;
	const char* address = "/composition/tempocontroller/tempo";
	for( const char* c = address; *c; ++c )
		out.push_back( static_cast< uint8_t >( *c ) );
	out.insert( out.end(), { 0, 0 } );
	out.insert( out.end(), { ',', 's', 'f', 0 } );
	out.insert( out.end(), { 'a', 0, 0, 0 } );
	out.insert( out.end(), { 0x42, 0xF0, 0x00, 0x00 } );
	return out;
}

std::string hex( const std::vector< uint8_t >& b )
{
	std::string out;
	char        buffer[ 4 ];
	for( uint8_t v : b )
	{
		std::snprintf( buffer, sizeof( buffer ), "%02x", v );
		out += buffer;
	}
	return out;
}

/// A receiving socket on 127.0.0.1, on a port the kernel picks -- never
/// Resolume's 7000.
struct Listener
{
	int fd = -1, port = 0;
	Listener()
	{
		fd = ::socket( AF_INET, SOCK_DGRAM, 0 );
		sockaddr_in a{};
		a.sin_family      = AF_INET;
		a.sin_addr.s_addr = htonl( INADDR_LOOPBACK );
		a.sin_port        = 0;
		if( fd < 0 || ::bind( fd, reinterpret_cast< sockaddr* >( &a ), sizeof( a ) ) != 0 )
			return;
		socklen_t n = sizeof( a );
		::getsockname( fd, reinterpret_cast< sockaddr* >( &a ), &n );
		port = ntohs( a.sin_port );
	}
	~Listener()
	{
		if( fd >= 0 )
			::close( fd );
	}
	/// One datagram, or empty after `seconds`.
	std::vector< uint8_t > receive( double seconds )
	{
		timeval tv{};
		tv.tv_sec  = static_cast< int >( seconds );
		tv.tv_usec = static_cast< int >( ( seconds - tv.tv_sec ) * 1e6 );
		::setsockopt( fd, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof( tv ) );
		std::vector< uint8_t > buffer( 1024 );
		const ssize_t          n = ::recv( fd, buffer.data(), buffer.size(), 0 );
		buffer.resize( n > 0 ? static_cast< size_t >( n ) : 0 );
		return buffer;
	}
};

/// An OSC message read back by the spec, not by the encoder's code.
struct Decoded
{
	bool        ok = false;
	std::string address, tags, text;
	float       value = 0.0f;
};

Decoded decode( const std::vector< uint8_t >& b )
{
	Decoded d;
	size_t  at       = 0;
	auto    readText = [ & ]( std::string& out ) {
		size_t end = at;
		while( end < b.size() && b[ end ] != 0 )
			++end;
		if( end >= b.size() )
			return false;
		out.assign( reinterpret_cast< const char* >( b.data() ) + at, end - at );
		at = ( end + 4 ) & ~static_cast< size_t >( 3 );// past the NUL, to the next multiple of 4
		for( size_t i = end; i < at; ++i )
			if( i >= b.size() || b[ i ] != 0 )
				return false;// padding must be NULs
		return true;
	};
	if( !readText( d.address ) || !readText( d.tags ) || d.tags.empty() || d.tags[ 0 ] != ',' )
		return d;
	for( size_t i = 1; i < d.tags.size(); ++i )
	{
		if( d.tags[ i ] == 's' )
		{
			if( !readText( d.text ) )
				return d;
		}
		else if( d.tags[ i ] == 'f' )
		{
			if( at + 4 > b.size() )
				return d;
			const uint32_t bits = ( uint32_t( b[ at ] ) << 24 ) | ( uint32_t( b[ at + 1 ] ) << 16 ) | ( uint32_t( b[ at + 2 ] ) << 8 ) |
								  uint32_t( b[ at + 3 ] );
			std::memcpy( &d.value, &bits, 4 );
			at += 4;
		}
		else
			return d;
	}
	d.ok = at == b.size();
	return d;
}

/// One frame of the plugin with Default BPM as its target (When Lost =
/// Default, no audio yet), so the send happens on frame one.
void defaultFrame( PatternPlugin& p, double t )
{
	injectSilence( p );
	p.SetBeatInfo( 100.0f, 0.0f );
	p.Advance( t );
	p.StepTempoSend( t );
}

PatternPlugin& armed( PatternPlugin& p, int port )
{
	p.ForceSecondsClock();
	p.SetFloatParameter( PT_WHEN_LOST, 1.0f );
	p.SetFloatParameter( PT_DEFAULT_BPM, 120.0f );
	// The port before the switch, always: the switch on first would send to
	// 7000, and a Resolume on this machine would take it.
	p.SetFloatParameter( PT_OSC_PORT, static_cast< float >( port ) );
	p.SetFloatParameter( PT_SEND_TEMPO, 1.0f );
	return p;
}
} // namespace

int runOsc()
{
	std::printf( "Tempo Out on the wire: the plugin's own socket to a listener on 127.0.0.1 (a kernel-chosen port,\n"
				 "never 7000), the datagram compared byte for byte with the message written out from the OSC spec\n\n" );

	Check( osc::Padded( 0 ) == 4 && osc::Padded( 1 ) == 4 && osc::Padded( 3 ) == 4 && osc::Padded( 4 ) == 8 && osc::Padded( 34 ) == 36,
		   "OSC string padding: 0, 1, 3 -> 4; 4 -> 8 (the terminator is not optional); 34 -> 36" );
	{
		const auto bytes = osc::AbsoluteFloat( osc::kTempoAddress, 87.25f );
		Check( bytes.size() == 48 && bytes[ 44 ] == 0x42 && bytes[ 45 ] == 0xAE && bytes[ 46 ] == 0x80 && bytes[ 47 ] == 0x00,
			   "87.25 encodes as 42 ae 80 00 at bytes 44..47 of 48" );
	}

	Listener first, second;
	if( first.port <= 0 || second.port <= 0 )
	{
		Check( false, "could not bind two listeners on 127.0.0.1" );
		return 1;
	}
	{
		PatternPlugin p;
		armed( p, first.port );
		defaultFrame( p, 0.0 );
		const auto got = first.receive( 1.0 );
		const auto want = expected120();
		Check( got == want, "the plugin's datagram is the 48 bytes Resolume takes as 120 BPM exactly (" +
								std::to_string( got.size() ) + " bytes: " + hex( got ) + ")" );
		const Decoded d = decode( got );
		Check( d.ok && d.address == "/composition/tempocontroller/tempo" && d.tags == ",sf" && d.text == "a" && d.value == 120.0f,
			   "  read back by the spec: " + d.address + " " + d.tags + " \"" + d.text + "\" " + F( d.value, 2 ) );

		// A new port: the next frame says it again, there.
		p.SetFloatParameter( PT_OSC_PORT, static_cast< float >( second.port ) );
		defaultFrame( p, 1.0 / 60.0 );
		const auto moved = second.receive( 1.0 );
		Check( moved == want, "OSC Port changed: the same 48 bytes arrive on the new port at once" );

		// Off: silence on both.
		p.SetFloatParameter( PT_SEND_TEMPO, 0.0f );
		for( int f = 2; f < 200; ++f )
			defaultFrame( p, f / 60.0 );
		Check( first.receive( 0.2 ).empty() && second.receive( 0.2 ).empty(), "Send Tempo off: nothing more on either port" );
	}

	std::printf( "\n  negative control -- must FAIL:\n" );
	{
		PatternPlugin p;
		armed( p, first.port );
		p.debugPlainFloat = true;
		defaultFrame( p, 0.0 );
		const auto    got = first.receive( 1.0 );
		const Decoded d   = decode( got );
		Check( got != expected120() && d.ok && d.tags == ",f",
			   "the plain-float form (`,f 120`, which Resolume reads as normalised and clamps to 500) fails the byte check (" +
				   std::to_string( got.size() ) + " bytes, tags " + d.tags + ")" );
	}
	return failures == 0 ? 0 : 1;
}

//---------------------------------------------------------------------------
// --diag: the constructor is quick and touches no disk; the log folder is
// made without a shell
//
// Arena 7.29 deinitialises one plugin on another thread while it
// instantiates the next, and the SDK deletes its prototype mid-instantiation
// when a constructor is slow: a constructor must take microseconds and do no
// I/O. The log folder is made at the first InitGL (`diag::init`); up to v0.2.1
// that ran `std::system( "mkdir -p '<folder>'" )` -- a shell forked from the
// host's GL thread, milliseconds, and a quote in the folder (a home folder
// called o'brien) ended the shell's string, so the folder was never made and
// nothing was ever logged. Run on its own: the log opens once per process.
//---------------------------------------------------------------------------
namespace
{
bool exists( const std::string& path )
{
	struct stat st;
	return ::stat( path.c_str(), &st ) == 0;
}
} // namespace

int runDiag()
{
	std::printf( "the constructor: quick, no disk; the log folder: made at InitGL without a shell, whatever it is called\n\n" );
	const char* tmp  = std::getenv( "TMPDIR" );
	std::string base = std::string( tmp != nullptr && *tmp != '\0' ? tmp : "/tmp" );
	if( base.back() != '/' )
		base += '/';
	base += "pntest-diag-XXXXXX";
	std::vector< char > buffer( base.begin(), base.end() );
	buffer.push_back( '\0' );
	if( ::mkdtemp( buffer.data() ) == nullptr )
	{
		std::printf( "  cannot make a temporary folder under %s\n", base.c_str() );
		return 1;
	}
	const std::string root   = buffer.data();
	const std::string folder = root + "/o'brien/Library/Logs/pattern";
	::setenv( "PATTERN_LOG_DIR", folder.c_str(), 1 );

	// The first instance in the process, as Arena makes it: timed, and with
	// the log folder named and not yet made.
	double firstMs = 0.0, worstMs = 0.0;
	{
		const auto start = std::chrono::steady_clock::now();
		auto       first = std::make_unique< PatternPlugin >();
		firstMs          = std::chrono::duration< double, std::milli >( std::chrono::steady_clock::now() - start ).count();
		for( int i = 0; i < 50; ++i )
		{
			const auto t0 = std::chrono::steady_clock::now();
			PatternPlugin p;
			worstMs = std::max( worstMs, std::chrono::duration< double, std::milli >( std::chrono::steady_clock::now() - t0 ).count() );
		}
	}
	Check( firstMs < 2.0 && worstMs < 2.0, "the first constructor in the process took " + F( firstMs, 3 ) + " ms, the worst of the next 50 " +
											   F( worstMs, 3 ) + " ms (allowed 2)" );
	Check( !exists( root + "/o'brien" ), "and 51 constructors touched no disk: the log folder is not there yet" );

	const auto start = std::chrono::steady_clock::now();
	diag::init();
	const double initMs = std::chrono::duration< double, std::milli >( std::chrono::steady_clock::now() - start ).count();
	diag::info( "pntest --diag" );
	const std::string path = diag::logPath();
	std::string       text;
	{
		std::ifstream file( path );
		text.assign( std::istreambuf_iterator< char >( file ), std::istreambuf_iterator< char >() );
	}
	Check( exists( folder ) && text.find( "pntest --diag" ) != std::string::npos,
		   "InitGL's diag::init makes a log folder with a quote in its path, three levels deep, and logs into it (" +
			   std::string( exists( folder ) ? "made" : "NOT made" ) + ", " + F( initMs, 3 ) + " ms with the first line written)" );

	std::printf( "\n  negative control -- must FAIL:\n" );
	const std::string other = root + "/o'neill/Library/Logs/pattern";
	{
		// v0.2.1's way, run here and not in the plugin. The shell's own
		// complaint about the quote goes to /dev/null with our stderr.
		const std::string command = "mkdir -p '" + other + "'";
		const int         saved   = ::dup( 2 );
		const int         null    = ::open( "/dev/null", O_WRONLY );
		::dup2( null, 2 );
		(void)std::system( command.c_str() );
		::dup2( saved, 2 );
		::close( null );
		::close( saved );
		Check( !exists( other ), "the shell's `mkdir -p '<folder>'` (v0.2.1) does not make a folder with a quote in it (" +
									 std::string( exists( other ) ? "made" : "not made" ) + ")" );
	}

	// Leave nothing behind.
	::unlink( path.c_str() );
	for( const std::string& made : { folder, other } )
		for( std::string dir = made; dir.size() > root.size(); dir = dir.substr( 0, dir.rfind( '/' ) ) )
			::rmdir( dir.c_str() );
	::rmdir( root.c_str() );
	return failures == 0 ? 0 : 1;
}

//---------------------------------------------------------------------------
// --names, --list, --font
//---------------------------------------------------------------------------
int runNames()
{
	PatternPlugin plugin;
	std::printf( "names longer than FFGL's 16 characters, and duplicates -- as written, and as Resolume\n"
				 "addresses them (lower case, no spaces: two names that reduce alike are ONE parameter there)\n\n" );
	int                        bad = 0;
	std::vector< std::string > seen, reduced;
	auto reduce = []( const char* name ) {
		std::string out;
		for( const char* c = name; *c; ++c )
			if( *c != ' ' )
				out += static_cast< char >( std::tolower( static_cast< unsigned char >( *c ) ) );
		return out;
	};
	for( unsigned int id = 0; id < PT_COUNT_; ++id )
	{
		const char* name = plugin.GetParamName( id );
		if( name == nullptr )
			continue;
		if( std::strlen( name ) > 16 )
		{
			std::printf( "  %-3u  %-28s %zu characters\n", id, name, std::strlen( name ) );
			++bad;
		}
		if( std::find( seen.begin(), seen.end(), std::string( name ) ) != seen.end() )
		{
			std::printf( "  %-3u  %-28s is a duplicate\n", id, name );
			++bad;
		}
		else if( std::find( reduced.begin(), reduced.end(), reduce( name ) ) != reduced.end() )
		{
			std::printf( "  %-3u  %-28s reduces to '%s', which another name already does\n", id, name, reduce( name ).c_str() );
			++bad;
		}
		seen.emplace_back( name );
		reduced.emplace_back( reduce( name ) );
		for( unsigned int e = 0; e < plugin.GetNumParamElements( id ); ++e )
		{
			const char* el = plugin.GetParamElementName( id, e );
			if( el != nullptr && std::strlen( el ) > 16 )
			{
				std::printf( "  %-3u  %-28s element %u: %s\n", id, name, e, el );
				++bad;
			}
		}
	}

	// What the host shows in place of a value, asked for every id with no
	// host behind the plugin -- the SDK's own default would crash here.
	{
		std::string all;
		for( unsigned int id = 0; id < PT_COUNT_; ++id )
		{
			const char* shown = plugin.GetParameterDisplay( id );
			all += std::string( shown ? shown : "(null)" ) + "|";
		}
		const std::string bpm = plugin.GetParameterDisplay( PT_BPM );
		plugin.SetFloatParameter( PT_BPM, 0.5f );
		const std::string bpm130 = plugin.GetParameterDisplay( PT_BPM );
		const bool ok = bpm == "125.0 BPM" && bpm130 == "130.0 BPM";
		std::printf( "\n  the BPM slider shows \"%s\" by default and \"%s\" at 0.5 (every id answered: %zu characters)\n",
					 bpm.c_str(), bpm130.c_str(), all.size() );
		if( !ok )
			++bad;
	}
	std::printf( "\n  %d problem(s)\n", bad );
	return bad == 0 ? 0 : 1;
}

int runList()
{
	PatternPlugin plugin;
	std::printf( "%-4s %-22s %-9s %10s   %-16s\n", "id", "name", "kind", "value", "range" );
	for( unsigned int id = 0; id < PT_COUNT_; ++id )
	{
		const char* name = plugin.GetParamName( id );
		if( IsAbout( id ) )
		{
			std::printf( "%-4u %-22s %-9s %10s   %-16s\n", id, name ? name : "", "about", "-", "-" );
			continue;
		}
		if( id == PT_AUDIO )
		{
			std::printf( "%-4u %-22s %-9s %10s   %-16s\n", id, name ? name : "", "buffer", "-", "-" );
			continue;
		}
		const char* kind = "standard";
		switch( plugin.GetParamType( id ) )
		{
		case FF_TYPE_BOOLEAN: kind = "boolean"; break;
		case FF_TYPE_EVENT: kind = "event"; break;
		case FF_TYPE_INTEGER: kind = "integer"; break;
		case FF_TYPE_OPTION: kind = "option"; break;
		case FF_TYPE_TEXT: kind = "text"; break;
		default: break;
		}
		RangeStruct range = plugin.GetParamRange( id );
		// An option's range reads back 0..1 whatever its element count (the
		// fleet trap), so the real one is printed for the sweep.
		if( plugin.GetParamType( id ) == FF_TYPE_OPTION )
		{
			range.min = 0.0f;
			range.max = static_cast< float >( std::max( 1u, plugin.GetNumParamElements( id ) ) ) - 1.0f;
		}
		if( plugin.GetParamType( id ) == FF_TYPE_BOOLEAN )
		{
			range.min = 0.0f;
			range.max = 1.0f;
		}
		char rangeText[ 32 ] = {};
		std::snprintf( rangeText, sizeof( rangeText ), "[%g .. %g]", range.min, range.max );
		std::printf( "%-4u %-22s %-9s %10.4f   %-16s\n", id, name ? name : "", kind, plugin.GetFloatParameter( id ), rangeText );
	}
	return 0;
}

int runFont()
{
	std::printf( "the font\n\n" );
	int blank = 0, dup = 0;
	std::vector< std::pair< std::string, int > > seen;
	for( int code = 32; code < 127; ++code )
	{
		const char* const* g = font::Glyph( code );
		std::string        key;
		bool               lit = false;
		for( int y = 0; y < font::kHeight; ++y )
		{
			key += g[ y ];
			for( int x = 0; x < font::kWidth; ++x )
				lit = lit || g[ y ][ x ] == '#';
		}
		if( code != 32 && !lit )
		{
			std::printf( "  glyph %d ('%c') is blank\n", code, code );
			++blank;
		}
		for( const auto& s : seen )
			if( code != 32 && s.first == key )
			{
				std::printf( "  glyph %d ('%c') duplicates %d ('%c')\n", code, code, s.second, s.second );
				++dup;
			}
		seen.emplace_back( key, code );
	}
	// The characters a pattern screen actually draws, printed for a human.
	const char* used = "0123456789ABCDEF#-.|*?POSTBMD";
	for( const char* c = used; *c; ++c )
	{
		const char* const* g = font::Glyph( *c );
		std::printf( "  '%c'\n", *c );
		for( int y = 0; y < font::kHeight; ++y )
			std::printf( "      %s\n", g[ y ] );
	}
	std::printf( "\n  %d blank, %d duplicated\n", blank, dup );
	return ( blank == 0 && dup == 0 ) ? 0 : 1;
}

//---------------------------------------------------------------------------
// --grid
//---------------------------------------------------------------------------
namespace
{
/// Render `frames` frames of the drum pattern and hand back the last one,
/// the screen and the layout the plugin used for it.
Image renderGrid( PatternPlugin& p, Gl& gl, int frames, Screen& screen, Layout& layout )
{
	Synth beats;
	beats.kind = Synth::Beats;
	beats.bpm  = 125.0;
	float bins[ kBins ];
	Image img;
	for( int f = 0; f < frames; ++f )
	{
		beats.bins( f, bins );
		inject( p, bins );
		img = gl.frame( f / 60.0 );
	}
	screen = p.BuildScreen();
	layout = p.LayoutFor( gl.target.w, gl.target.h );
	return img;
}

struct GridResult
{
	long blocks = 0, badBlocks = 0;///< s x s blocks inside the screen area that are not one colour
	long outside = 0, badOutside = 0;///< pixels outside the screen area that are not the background
	int  glyphPixels = 0, badGlyphPixels = 0;///< pixels of the probed cells that are not the font's bit
	int  litExpected = 0;///< of those, the ones the table says are lit
};

GridResult measureGrid( const Image& img, const Screen& s, const Layout& l, const Palette& pal, int cursorScreenRow )
{
	GridResult r;
	const int  sc = l.scale;
	const int  W = img.w, H = img.h;
	const int  sx0 = l.originX, sy0 = l.originY;
	const int  sx1 = sx0 + l.screenW * sc, sy1 = sy0 + l.screenH * sc;

	// Every s x s block aligned to the origin, inside the screen and inside
	// the raster, is one colour. A block cut by the raster's edge is judged
	// on the part that is there.
	for( int by = std::max( sy0, sy0 + ( ( 0 - sy0 ) / sc ) * sc ); by < std::min( sy1, H ); by += sc )
	{
		if( by + sc <= 0 )
			continue;
		for( int bx = sx0 + std::max( 0, ( 0 - sx0 ) / sc ) * sc; bx < std::min( sx1, W ); bx += sc )
		{
			if( bx + sc <= 0 )
				continue;
			int fx = -1, fy = -1;
			bool ok = true;
			for( int y = std::max( by, 0 ); y < std::min( by + sc, H ) && ok; ++y )
				for( int x = std::max( bx, 0 ); x < std::min( bx + sc, W ); ++x )
				{
					if( fx < 0 )
					{
						fx = x;
						fy = y;
					}
					else if( !img.same( x, y, fx, fy ) )
					{
						ok = false;
						break;
					}
				}
			++r.blocks;
			r.badBlocks += !ok;
		}
	}

	// Outside the screen: the background, exactly (to the unorm rounding).
	for( int y = 0; y < H; ++y )
		for( int x = 0; x < W; ++x )
		{
			if( x >= sx0 && x < sx1 && y >= sy0 && y < sy1 )
				continue;
			++r.outside;
			r.badOutside += !img.is( x, y, pal.rgb[ PAL_BACK ] );
		}

	// Probed cells, compared with the font table bit for bit at this scale,
	// in the palette entries the screen says: every cell of the cursor row,
	// the row above it and the counter row whose whole block is on the
	// raster -- then any other row, for a Scale at which those are cropped
	// off -- up to a dozen spread across them. `litExpected` counts the
	// pixels the table says are lit, so a run of blank cells cannot pass this
	// by having nothing to draw.
	std::vector< std::pair< int, int > > candidates;
	std::vector< int >                   rowsToTry = { cursorScreenRow, cursorScreenRow - 1, 0 };
	for( int row = 0; row < s.rows; ++row )// then every other row, for a raster the cursor row misses
		if( std::find( rowsToTry.begin(), rowsToTry.end(), row ) == rowsToTry.end() )
			rowsToTry.push_back( row );
	for( int row : rowsToTry )
	{
		if( row < 0 || row >= s.rows )
			continue;
		if( candidates.size() >= 24 )
			break;
		for( int col = 0; col < s.cols; ++col )
		{
			const int x0 = sx0 + col * Screen::kCellW * sc, y0 = sy0 + row * Screen::kCellH * sc;
			if( x0 >= 0 && y0 >= 0 && x0 + Screen::kCellW * sc <= W && y0 + Screen::kCellH * sc <= H )
				candidates.emplace_back( col, row );
		}
	}
	const size_t step = std::max< size_t >( 1, candidates.size() / 12 );
	for( size_t i = 0; i < candidates.size(); i += step )
	{
		const int         col  = candidates[ i ].first, row = candidates[ i ].second;
		const ScreenCell& cell = s.At( col, row );
		for( int cy = 0; cy < Screen::kCellH; ++cy )
			for( int cx = 0; cx < Screen::kCellW; ++cx )
			{
				const bool   lit  = cx < font::kWidth && cy < font::kHeight && font::Bit( cell.glyph, cx, cy );
				const float* want = pal.rgb[ lit ? cell.fg : cell.bg ];
				for( int dy = 0; dy < sc; ++dy )
					for( int dx = 0; dx < sc; ++dx )
					{
						const int x = sx0 + ( col * Screen::kCellW + cx ) * sc + dx;
						const int y = sy0 + ( row * Screen::kCellH + cy ) * sc + dy;
						++r.glyphPixels;
						r.litExpected += lit;
						r.badGlyphPixels += !img.is( x, y, want );
					}
			}
	}
	return r;
}
} // namespace

int runGrid()
{
	std::printf( "every glyph on the whole-pixel grid, at every Scale, at two rasters\n\n"
				 "  at Scale s every s x s block aligned to the plugin's origin is one colour; outside the screen is\n"
				 "  the theme background; probed cells equal the font table's bits at that scale\n\n" );
	if( !openGL() )
		return 1;
	std::printf( "  GL %s\n\n", glGetString( GL_VERSION ) );

	for( const Raster& ra : kRasters )
		for( int scale : { 0, 1, 2, 3, 4 } )
			for( int channels : { 4, 8 } )
			{
				PatternPlugin p;
				p.ForceSecondsClock();
				p.SetBeatInfo( 125.0f, 0.0f );
				p.SetFloatParameter( PT_SCALE, static_cast< float >( scale ) );
				p.SetFloatParameter( PT_CHANNELS, channels == 8 ? 1.0f : 0.0f );
				p.SetFloatParameter( PT_SHOW_EFFECTS, channels == 8 ? 0.0f : 1.0f );
				p.SetFloatParameter( PT_THEME, static_cast< float >( scale % 3 ) );
				Gl     gl( p, ra.w, ra.h );
				Screen s;
				Layout l;
				const Image img = renderGrid( p, gl, 90, s, l );
				const GridResult r = measureGrid( img, s, l, PaletteFor( scale % 3 ), s.CursorRow( p.CurrentDisplay() ) );
				const std::string where = std::to_string( ra.w ) + "x" + std::to_string( ra.h ) + " Scale " +
										  ( scale == 0 ? "Auto(" + std::to_string( l.scale ) + ")" : std::to_string( scale ) ) +
										  ", " + std::to_string( channels ) + " ch";
				Check( r.badBlocks == 0 && r.blocks > 1000,
					   where + ": " + std::to_string( r.badBlocks ) + " of " + std::to_string( r.blocks ) + " blocks not one colour" );
				Check( r.badOutside == 0, where + ": " + std::to_string( r.badOutside ) + " of " + std::to_string( r.outside ) +
											  " pixels outside the screen not the background" );
				Check( r.badGlyphPixels == 0 && r.glyphPixels > 0 && r.litExpected > 0,
					   where + ": " + std::to_string( r.badGlyphPixels ) + " of " + std::to_string( r.glyphPixels ) +
						   " probed glyph pixels differ from the font table (" + std::to_string( r.litExpected ) + " lit)" );
			}

	// Auto picks the largest whole scale that fits, and the picture has notes
	// in it (the drum pattern wrote some), so the probes were not all blanks.
	{
		PatternPlugin p;
		p.ForceSecondsClock();
		p.SetBeatInfo( 125.0f, 0.0f );
		Gl     gl( p, 1280, 720 );
		Screen s;
		Layout l;
		renderGrid( p, gl, 90, s, l );
		const int fitW = 1280 / s.PixelWidth(), fitH = 720 / s.PixelHeight();
		Check( l.scale == std::min( fitW, fitH ) && l.scale >= 2,
			   "1280x720 Auto: scale " + std::to_string( l.scale ) + " is the largest that fits " + std::to_string( s.PixelWidth() ) +
				   "x" + std::to_string( s.PixelHeight() ) );
		Check( writtenCells( p.State(), 64, 4 ) > 8, "the drum pattern wrote notes (" + std::to_string( writtenCells( p.State(), 64, 4 ) ) + " cells)" );
		Check( ( 1280 - s.PixelWidth() * l.scale ) / 2 == l.originX, "and the screen is centred on a whole pixel" );
	}

	// A resize mid-run changes the layout and nothing in the pattern.
	{
		PatternPlugin p;
		p.ForceSecondsClock();
		p.SetBeatInfo( 125.0f, 0.0f );
		Screen s;
		Layout l;
		std::vector< Cell > before;
		{
			Gl gl( p, 640, 360 );
			renderGrid( p, gl, 90, s, l );
			for( int r = 0; r < 64; ++r )
				for( int k = 0; k < 4; ++k )
					before.push_back( p.State().At( r, k ) );
		}
		bool same = true;
		{
			Gl gl( p, 320, 180 );
			injectSilence( p );
			gl.frame( 90 / 60.0 );
			size_t i = 0;
			for( int r = 0; r < 64; ++r )
				for( int k = 0; k < 4; ++k, ++i )
				{
					const Cell& c = p.State().At( r, k );
					same = same && c.written == before[ i ].written && c.note == before[ i ].note && c.volume == before[ i ].volume;
				}
			l = p.LayoutFor( 320, 180 );
		}
		Check( same && l.scale == 1, "resize 640x360 -> 320x180 mid-run keeps every cell (now Scale 1)" );
	}

	// Hide Screen: every pixel transparent black -- over a magenta sentinel,
	// so a frame the plugin skipped without clearing cannot pass -- while the
	// listening carries on underneath.
	auto notClear = []( const Image& img ) {
		long n = 0;
		for( size_t i = 0; i + 3 < img.px.size(); i += 4 )
			n += ( img.px[ i ] | img.px[ i + 1 ] | img.px[ i + 2 ] | img.px[ i + 3 ] ) != 0 ? 1 : 0;
		return n;
	};
	{
		PatternPlugin p;
		p.ForceSecondsClock();
		p.SetBeatInfo( 125.0f, 0.0f );
		p.SetFloatParameter( PT_HIDE_SCREEN, 1.0f );
		Gl          gl( p, 640, 360 );
		Screen      s;
		Layout      l;
		const Image img = renderGrid( p, gl, 90, s, l );
		Check( notClear( img ) == 0 && writtenCells( p.State(), 64, 4 ) > 0,
			   "Hide Screen: " + std::to_string( notClear( img ) ) + " of " + std::to_string( img.px.size() / 4 ) +
				   " pixels not transparent black, and the drum pattern still wrote " +
				   std::to_string( writtenCells( p.State(), 64, 4 ) ) + " cells underneath" );
	}

	std::printf( "\n  negative control -- must FAIL:\n" );
	{
		// What Hide Screen would leave if it returned without clearing: the
		// sentinel the harness put there.
		PatternPlugin p;
		p.ForceSecondsClock();
		p.SetFloatParameter( PT_HIDE_SCREEN, 1.0f );
		Gl gl( p, 640, 360 );
		p.DeInitGL();// ProcessOpenGL now returns before touching the target
		const Image img = gl.frame( 0.0 );
		Check( notClear( img ) > 0, "a frame nobody cleared is rejected (" + std::to_string( notClear( img ) ) +
										" sentinel pixels, first " + img.str( 0, 0 ) + ")" );
	}
	{
		PatternPlugin p;
		p.ForceSecondsClock();
		p.SetBeatInfo( 125.0f, 0.0f );
		p.SetFloatParameter( PT_SCALE, 1.0f );
		p.debugFractionalScale = 1.5f;
		Gl     gl( p, 640, 360 );
		Screen s;
		Layout l;
		const Image      img = renderGrid( p, gl, 90, s, l );
		const GridResult r   = measureGrid( img, s, l, PaletteFor( 0 ), s.CursorRow( p.CurrentDisplay() ) );
		Check( r.badGlyphPixels > 0, "a fractional scale of 1.5 is rejected (" + std::to_string( r.badGlyphPixels ) +
										 " glyph pixels off the table, " + std::to_string( r.badBlocks ) + " blocks)" );
	}
	return failures == 0 ? 0 : 1;
}

//---------------------------------------------------------------------------
// --glstate: the host's GL state comes back as it was handed over
//
// A host's state is dirtied before InitGL and before every draw -- its own
// framebuffers for drawing and reading, a viewport, blending, a scissor box,
// culling with its winding, depth, a colour mask, a clear colour, a program,
// a vertex array, textures on units 0, 1 and 3 with unit 3 active, a pixel-
// unpack buffer and an unpack alignment, row length and skips -- and after
// each call every one of them must read back as it was, with no GL error.
// And the picture drawn under that state must be the picture drawn under the
// default one, byte for byte: a scissor box, culling, a colour mask or an
// unpack buffer the plugin inherited would eat the draw or the uploads.
//---------------------------------------------------------------------------
namespace
{
GLuint hostProgram()
{
	const char* vs = "#version 410 core\nvoid main() { gl_Position = vec4( 0.0 ); }\n";
	const char* fs = "#version 410 core\nout vec4 c;\nvoid main() { c = vec4( 1.0 ); }\n";
	const GLuint v = glCreateShader( GL_VERTEX_SHADER ), f = glCreateShader( GL_FRAGMENT_SHADER );
	glShaderSource( v, 1, &vs, nullptr );
	glShaderSource( f, 1, &fs, nullptr );
	glCompileShader( v );
	glCompileShader( f );
	const GLuint prog = glCreateProgram();
	glAttachShader( prog, v );
	glAttachShader( prog, f );
	glLinkProgram( prog );
	glDeleteShader( v );
	glDeleteShader( f );
	return prog;
}

/// Everything back to GL's defaults, with nothing bound.
void defaultState( int w, int h )
{
	glBindFramebuffer( GL_FRAMEBUFFER, 0 );
	glViewport( 0, 0, w, h );
	glDisable( GL_BLEND );
	glBlendFuncSeparate( GL_ONE, GL_ZERO, GL_ONE, GL_ZERO );
	glDisable( GL_SCISSOR_TEST );
	glDisable( GL_CULL_FACE );
	glFrontFace( GL_CCW );
	glDisable( GL_DEPTH_TEST );
	glColorMask( GL_TRUE, GL_TRUE, GL_TRUE, GL_TRUE );
	glClearColor( 0.0f, 0.0f, 0.0f, 0.0f );
	glUseProgram( 0 );
	glBindVertexArray( 0 );
	for( const int unit : { 3, 1, 0 } )
	{
		glActiveTexture( static_cast< GLenum >( GL_TEXTURE0 + unit ) );
		glBindTexture( GL_TEXTURE_2D, 0 );
	}
	glBindBuffer( GL_PIXEL_UNPACK_BUFFER, 0 );
	glPixelStorei( GL_UNPACK_ALIGNMENT, 4 );
	glPixelStorei( GL_UNPACK_ROW_LENGTH, 0 );
	glPixelStorei( GL_UNPACK_SKIP_PIXELS, 0 );
	glPixelStorei( GL_UNPACK_SKIP_ROWS, 0 );
}

/// A host's own objects, and the state it hands over with them bound.
struct HostState
{
	int    w, h;
	GLuint drawFbo, readFbo;
	GLuint program = 0, vao = 0, tex[ 3 ] = {}, unpack = 0;

	HostState( int width, int height, GLuint draw, GLuint read ) : w( width ), h( height ), drawFbo( draw ), readFbo( read )
	{
		program = hostProgram();
		glGenVertexArrays( 1, &vao );
		glGenTextures( 3, tex );
		for( GLuint t : tex )
		{
			glBindTexture( GL_TEXTURE_2D, t );
			glTexImage2D( GL_TEXTURE_2D, 0, GL_RGBA8, 4, 4, 0, GL_RGBA, GL_UNSIGNED_BYTE, nullptr );
		}
		glBindTexture( GL_TEXTURE_2D, 0 );
		glGenBuffers( 1, &unpack );
		glBindBuffer( GL_PIXEL_UNPACK_BUFFER, unpack );
		glBufferData( GL_PIXEL_UNPACK_BUFFER, 64, nullptr, GL_STREAM_DRAW );
		glBindBuffer( GL_PIXEL_UNPACK_BUFFER, 0 );
	}
	~HostState()
	{
		glDeleteProgram( program );
		glDeleteVertexArrays( 1, &vao );
		glDeleteTextures( 3, tex );
		glDeleteBuffers( 1, &unpack );
	}

	void apply() const
	{
		glBindFramebuffer( GL_DRAW_FRAMEBUFFER, drawFbo );
		glBindFramebuffer( GL_READ_FRAMEBUFFER, readFbo );
		glViewport( 3, 5, w - 7, h - 9 );
		glEnable( GL_BLEND );
		glBlendFuncSeparate( GL_SRC_ALPHA, GL_ONE, GL_ONE, GL_ZERO );
		glEnable( GL_SCISSOR_TEST );
		glScissor( 10, 10, w / 3, h / 3 );
		glEnable( GL_CULL_FACE );
		glFrontFace( GL_CW );// the plugin's one triangle is counter-clockwise: a back face here
		glEnable( GL_DEPTH_TEST );
		glColorMask( GL_TRUE, GL_TRUE, GL_TRUE, GL_FALSE );
		glClearColor( 0.1f, 0.2f, 0.3f, 0.4f );
		glUseProgram( program );
		glBindVertexArray( vao );
		for( int i = 0; i < 3; ++i )
		{
			glActiveTexture( static_cast< GLenum >( GL_TEXTURE0 + ( i == 2 ? 3 : i ) ) );
			glBindTexture( GL_TEXTURE_2D, tex[ i ] );
		}
		glBindBuffer( GL_PIXEL_UNPACK_BUFFER, unpack );
		glPixelStorei( GL_UNPACK_ALIGNMENT, 8 );
		glPixelStorei( GL_UNPACK_ROW_LENGTH, 7 );
		glPixelStorei( GL_UNPACK_SKIP_PIXELS, 1 );
		glPixelStorei( GL_UNPACK_SKIP_ROWS, 2 );
	}

	/// The things that did not come back as `apply` left them; errors count.
	int wrong() const
	{
		GLint     vp[ 4 ], i = 0, sc[ 4 ];
		GLfloat   cc[ 4 ];
		GLboolean mask[ 4 ];
		int       n   = 0;
		auto      eq  = [ & ]( GLenum name, GLint want ) {
            glGetIntegerv( name, &i );
            n += i != want;
		};
		glGetIntegerv( GL_VIEWPORT, vp );
		n += vp[ 0 ] != 3 || vp[ 1 ] != 5 || vp[ 2 ] != w - 7 || vp[ 3 ] != h - 9;
		eq( GL_DRAW_FRAMEBUFFER_BINDING, static_cast< GLint >( drawFbo ) );
		eq( GL_READ_FRAMEBUFFER_BINDING, static_cast< GLint >( readFbo ) );
		n += !glIsEnabled( GL_BLEND );
		eq( GL_BLEND_SRC_RGB, GL_SRC_ALPHA );
		eq( GL_BLEND_DST_RGB, GL_ONE );
		eq( GL_BLEND_SRC_ALPHA, GL_ONE );
		eq( GL_BLEND_DST_ALPHA, GL_ZERO );
		n += !glIsEnabled( GL_SCISSOR_TEST );
		glGetIntegerv( GL_SCISSOR_BOX, sc );
		n += sc[ 0 ] != 10 || sc[ 1 ] != 10 || sc[ 2 ] != w / 3 || sc[ 3 ] != h / 3;
		n += !glIsEnabled( GL_CULL_FACE );
		eq( GL_FRONT_FACE, GL_CW );
		n += !glIsEnabled( GL_DEPTH_TEST );
		glGetBooleanv( GL_COLOR_WRITEMASK, mask );
		n += !mask[ 0 ] || !mask[ 1 ] || !mask[ 2 ] || mask[ 3 ];
		glGetFloatv( GL_COLOR_CLEAR_VALUE, cc );
		n += cc[ 0 ] != 0.1f || cc[ 1 ] != 0.2f || cc[ 2 ] != 0.3f || cc[ 3 ] != 0.4f;
		eq( GL_CURRENT_PROGRAM, static_cast< GLint >( program ) );
		eq( GL_VERTEX_ARRAY_BINDING, static_cast< GLint >( vao ) );
		eq( GL_ACTIVE_TEXTURE, GL_TEXTURE3 );
		for( int k = 0; k < 3; ++k )
		{
			glActiveTexture( static_cast< GLenum >( GL_TEXTURE0 + ( k == 2 ? 3 : k ) ) );
			eq( GL_TEXTURE_BINDING_2D, static_cast< GLint >( tex[ k ] ) );
		}
		glActiveTexture( GL_TEXTURE3 );
		eq( GL_PIXEL_UNPACK_BUFFER_BINDING, static_cast< GLint >( unpack ) );
		eq( GL_UNPACK_ALIGNMENT, 8 );
		eq( GL_UNPACK_ROW_LENGTH, 7 );
		eq( GL_UNPACK_SKIP_PIXELS, 1 );
		eq( GL_UNPACK_SKIP_ROWS, 2 );
		while( glGetError() != GL_NO_ERROR )
			++n;
		return n;
	}
};

struct GLStateRun
{
	int   wrongInit = 0, wrongDraw = 0;
	bool  initFailed = false;///< InitGL refused under the host's state (then retried under the default, so the draws still run)
	Image last;

	/// Pixels still holding the sentinel: a picture that was never drawn.
	int sentinel() const
	{
		int n = 0;
		for( size_t i = 0; i + 3 < last.px.size(); i += 4 )
			n += last.px[ i ] == 255 && last.px[ i + 1 ] == 0 && last.px[ i + 2 ] == 255;
		return n;
	}
};

/// 90 frames of the drum pattern; `host` set: under a host's state, read
/// back after InitGL and after every draw. `hide`: Hide Screen on.
GLStateRun glStateRun( int w, int h, bool host, bool hide, bool leak )
{
	GLStateRun r;
	PatternPlugin p;
	p.ForceSecondsClock();
	p.SetBeatInfo( 125.0f, 0.0f );
	p.SetFloatParameter( PT_HIDE_SCREEN, hide ? 1.0f : 0.0f );
	p.RendererForTest().debugLeakGLState = leak;
	Target    target( w, h ), other( w, h );
	HostState state( w, h, target.fbo, other.fbo );
	defaultState( w, h );
	while( glGetError() != GL_NO_ERROR )
	{
	}

	FFGLViewportStruct vp = { 0, 0, static_cast< FFUInt32 >( w ), static_cast< FFUInt32 >( h ) };
	if( host )
		state.apply();
	r.initFailed = p.InitGL( &vp ) != FF_SUCCESS;
	if( host )
		r.wrongInit = state.wrong();
	defaultState( w, h );
	if( r.initFailed )
	{
		p.DeInitGL();
		if( p.InitGL( &vp ) != FF_SUCCESS )
			std::printf( "  InitGL FAILED under the default state too\n" );
		defaultState( w, h );
	}

	Synth beats;
	beats.kind = Synth::Beats;
	beats.bpm  = 125.0;
	float bins[ kBins ];
	for( int f = 0; f < 90; ++f )
	{
		beats.bins( f, bins );
		inject( p, bins );
		glBindFramebuffer( GL_FRAMEBUFFER, target.fbo );
		glClearColor( 1.0f, 0.0f, 1.0f, 1.0f );// the sentinel
		glClear( GL_COLOR_BUFFER_BIT );
		defaultState( w, h );
		if( host )
			state.apply();
		ProcessOpenGLStruct pg = {};
		pg.HostFBO             = target.fbo;
		p.SetTime( f / 60.0 );
		p.ProcessOpenGL( &pg );
		if( host )
			r.wrongDraw += state.wrong();
		defaultState( w, h );
	}
	r.last = readBack( target );
	p.DeInitGL();
	defaultState( w, h );
	return r;
}

size_t differentBytes( const Image& a, const Image& b )
{
	size_t n = 0;
	for( size_t i = 0; i < a.px.size() && i < b.px.size(); ++i )
		n += a.px[ i ] != b.px[ i ];
	return n + ( a.px.size() > b.px.size() ? a.px.size() - b.px.size() : b.px.size() - a.px.size() );
}
} // namespace

int runGLState()
{
	if( !openGL() )
		return 1;
	std::printf( "the host's GL state comes back as it was handed over, and none of it reaches the picture\n"
				 "(a host's framebuffers, viewport, blend, scissor, cull, depth, colour mask, clear colour, program,\n"
				 " vertex array, textures on units 0, 1, 3 with 3 active, unpack buffer and store, before InitGL and every draw)\n\n" );
	for( const Raster& raster : kRasters )
		for( const bool hide : { false, true } )
		{
			const GLStateRun clean = glStateRun( raster.w, raster.h, false, hide, false );
			const GLStateRun dirty = glStateRun( raster.w, raster.h, true, hide, false );
			const size_t     diff  = differentBytes( clean.last, dirty.last );
			const std::string where = std::to_string( raster.w ) + "x" + std::to_string( raster.h ) + ( hide ? ", Hide Screen" : "" );
			Check( !dirty.initFailed && !clean.initFailed, where + ": InitGL under the host's state " +
															   ( dirty.initFailed ? "FAILED (its unpack buffer took the font upload)" : "succeeds" ) );
			Check( dirty.wrongInit == 0 && dirty.wrongDraw == 0,
				   where + ": " + std::to_string( dirty.wrongInit ) + " things not put back after InitGL, " +
					   std::to_string( dirty.wrongDraw ) + " over 90 draws (GL errors included)" );
			Check( diff == 0 && clean.sentinel() == 0,
				   where + ": the picture under the host's state is the default state's, byte for byte (" + std::to_string( diff ) +
					   " bytes differ; " + std::to_string( clean.sentinel() ) + " pixels left undrawn)" );
		}

	std::printf( "\n  negative control -- must FAIL:\n" );
	{
		const GLStateRun dirty = glStateRun( 320, 180, true, false, true );
		Check( dirty.wrongInit + dirty.wrongDraw > 0, "a draw that leaves the state as it left it is rejected (" +
														  std::to_string( dirty.wrongInit ) + " after InitGL, " +
														  std::to_string( dirty.wrongDraw ) + " over 90 draws)" );
	}
	return failures == 0 ? 0 : 1;
}

//---------------------------------------------------------------------------
// --bench
//---------------------------------------------------------------------------
int runBench()
{
	if( !openGL() )
		return 1;
	std::printf( "ms/frame: five passes of 200 frames after a 30-frame warm-up, the drum pattern playing,\n"
				 "fastest pass quoted, spread beside it. glFinish on both sides.\n\n" );
	std::printf( "  %-12s %-10s %-14s %s\n", "raster", "ms/frame", "spread", "% of a 60 fps frame" );
	const Raster sizes[] = { { 1280, 720 }, { 1920, 1080 }, { 3840, 2160 } };
	for( const Raster& s : sizes )
	{
		PatternPlugin p;
		p.ForceSecondsClock();
		p.SetBeatInfo( 125.0f, 0.0f );
		Gl                  gl( p, s.w, s.h );
		ProcessOpenGLStruct pg = {};
		pg.HostFBO             = gl.target.fbo;
		Synth beats;
		beats.kind = Synth::Beats;
		beats.bpm  = 125.0;
		float bins[ kBins ];
		int   frame = 0;
		auto  one   = [ & ]() {
			beats.bins( frame, bins );
			inject( p, bins );
			p.SetTime( frame / 60.0 );
			p.ProcessOpenGL( &pg );
			++frame;
		};
		for( int f = 0; f < 30; ++f )
			one();
		glFinish();
		double best = 1e9, worst = 0.0;
		for( int pass = 0; pass < 5; ++pass )
		{
			const auto start = std::chrono::steady_clock::now();
			for( int f = 0; f < 200; ++f )
				one();
			glFinish();
			const double ms = std::chrono::duration< double, std::milli >( std::chrono::steady_clock::now() - start ).count() / 200.0;
			best            = std::min( best, ms );
			worst           = std::max( worst, ms );
		}
		std::printf( "  %-12s %-10s %-14s %.1f%%\n", ( std::to_string( s.w ) + "x" + std::to_string( s.h ) ).c_str(),
					 F( best ).c_str(), ( F( best ) + "-" + F( worst ) ).c_str(), 100.0 * best / ( 1000.0 / 60.0 ) );
	}
	return 0;
}

//---------------------------------------------------------------------------
// --out and --pipe share the audio sources and the cue script.
//---------------------------------------------------------------------------
namespace
{
using Track = std::vector< std::pair< int, float > >;

std::map< std::string, Track > loadScript( const std::string& path, std::string& error )
{
	std::map< std::string, Track > tracks;
	std::ifstream                  file( path );
	if( !file )
	{
		error = "cannot open " + path;
		return tracks;
	}
	std::string line;
	int         lineNumber = 0;
	while( std::getline( file, line ) )
	{
		++lineNumber;
		const size_t hash = line.find( '#' );
		if( hash != std::string::npos )
			line.erase( hash );
		std::istringstream in( line );
		int                frame = 0;
		if( !( in >> frame ) )
			continue;
		std::vector< std::string > words;
		std::string                word;
		while( in >> word )
			words.push_back( word );
		const std::string where = path + ":" + std::to_string( lineNumber ) + ": expected `frame Parameter Name value`";
		if( words.empty() )
		{
			error = where;
			return {};
		}
		std::string  name;
		float        value  = 0.0f;
		const size_t equals = words.back().find( '=' );
		if( words.size() == 1 || equals != std::string::npos )
		{
			if( equals == std::string::npos )
			{
				error = where;
				return {};
			}
			value = std::strtof( words.back().substr( equals + 1 ).c_str(), nullptr );
			words.back().erase( equals );
		}
		else
		{
			value = std::strtof( words.back().c_str(), nullptr );
			words.pop_back();
		}
		for( const std::string& part : words )
			if( !part.empty() )
				name += name.empty() ? part : " " + part;
		if( name.empty() )
		{
			error = where;
			return {};
		}
		tracks[ name ].emplace_back( frame, value );
	}
	for( auto& entry : tracks )
		std::sort( entry.second.begin(), entry.second.end() );
	return tracks;
}

float valueAt( const Track& track, int frame )
{
	if( track.empty() )
		return 0.0f;
	if( frame <= track.front().first )
		return track.front().second;
	if( frame >= track.back().first )
		return track.back().second;
	for( size_t i = 1; i < track.size(); ++i )
		if( frame <= track[ i ].first )
		{
			const auto& a    = track[ i - 1 ];
			const auto& b    = track[ i ];
			const float span = static_cast< float >( b.first - a.first );
			const float t    = span > 0.0f ? static_cast< float >( frame - a.first ) / span : 1.0f;
			return a.second + ( b.second - a.second ) * t;
		}
	return track.back().second;
}

struct RunOptions
{
	int         width = 640, height = 360;
	int         frames = 120;///< --pipe: 0 means until the reader hangs up
	double      fps    = 60.0;
	double      hostBpm  = 0.0;///< 0: leave the SDK's 120
	double      audioBpm = 0.0;///< the preset's tempo; 0 keeps the preset's 120
	double      audioUntil = 0.0;///< seconds after which the preset falls silent; 0 never
	std::string audio;         ///< a Synth preset
	std::string wavPath, spectrumPath, scriptPath, outPath;
	std::vector< std::pair< std::string, std::string > > sets;
	bool                                                 pipe = false;
	int                                                  repeat = 1;///< draws per instant, at one host time
};

/// Everything --out and --pipe share: the plugin set up, the audio source
/// chosen, the cue script bound. `perFrame( f )` writes the frame's bins and
/// cues into the plugin; returns false when the audio has run out.
struct Session
{
	PatternPlugin plugin;
	Synth         synth;
	bool          haveSynth = false;
	Wav           wav;
	bool          haveWav = false;
	std::vector< std::vector< float > > spectrum;
	std::map< unsigned int, Track >     automation;
	Track                               hostBpmTrack;
	std::map< int, Track >              binTracks;
	double                              hostBpm = 0.0;
	double                              fps     = 60.0;
	double                              audioUntil = 0.0;

	bool setUp( const RunOptions& o, std::string& error )
	{
		plugin.ForceSecondsClock();
		fps        = o.fps;
		hostBpm    = o.hostBpm;
		audioUntil = o.audioUntil;
		if( o.audio == "house" )
		{
			// The release video's groove rendered as audio, through the FFT
			// like a --wav: attacks smeared over frames as music's are, which
			// the one-frame bursts of the other presets never are.
			const double seconds = ( o.frames > 0 ? o.frames / o.fps : 60.0 ) + 1.0;
			wav     = Groove::render( Groove::House, o.audioBpm > 0.0 ? o.audioBpm : 124.0, seconds );
			haveWav = true;
			plugin.SetSampleRate( static_cast< unsigned int >( wav.rate ) );
		}
		else if( !o.audio.empty() )
		{
			if( !Synth::parse( o.audio, synth ) )
			{
				error = "unknown --audio preset '" + o.audio + "' (silence, noise, tone[:bin], metronome, beats, sweep, house)";
				return false;
			}
			synth.fps = o.fps;
			if( o.audioBpm > 0.0 )
				synth.bpm = o.audioBpm;
			haveSynth = true;
		}
		if( !o.wavPath.empty() )
		{
			if( !wav.load( o.wavPath, error ) )
				return false;
			haveWav = true;
			plugin.SetSampleRate( static_cast< unsigned int >( wav.rate ) );
		}
		if( !o.spectrumPath.empty() )
		{
			spectrum = loadSpectrum( o.spectrumPath, error );
			if( !error.empty() || spectrum.empty() )
			{
				if( error.empty() )
					error = "empty spectrum";
				return false;
			}
		}
		std::map< std::string, unsigned int > byName;
		for( unsigned int id = 0; id < PT_COUNT_; ++id )
			if( id != PT_AUDIO && !IsAbout( id ) )
				if( const char* name = plugin.GetParamName( id ) )
					byName[ name ] = id;
		for( const auto& kv : o.sets )
		{
			const auto found = byName.find( kv.first );
			if( found == byName.end() )
			{
				error = "no parameter named '" + kv.first + "'";
				return false;
			}
			plugin.SetFloatParameter( found->second, static_cast< float >( std::atof( kv.second.c_str() ) ) );
		}
		if( !o.scriptPath.empty() )
		{
			const auto tracks = loadScript( o.scriptPath, error );
			if( !error.empty() )
				return false;
			for( const auto& entry : tracks )
			{
				if( entry.first == "Host BPM" )
				{
					hostBpmTrack = entry.second;
					continue;
				}
				if( entry.first.rfind( "Bin ", 0 ) == 0 )
				{
					const int b = std::atoi( entry.first.c_str() + 4 );
					if( b < 0 || b >= kBins )
					{
						error = "the script names \"" + entry.first + "\"; bins are 0..63";
						return false;
					}
					binTracks[ b ] = entry.second;
					continue;
				}
				const auto found = byName.find( entry.first );
				if( found == byName.end() )
				{
					error = "the script names \"" + entry.first + "\", which is not an automatable parameter (try --list)";
					return false;
				}
				automation[ found->second ] = entry.second;
			}
		}
		return true;
	}

	/// The audio's own length in frames, or 0 for none.
	int audioFrames() const
	{
		if( haveWav )
			return static_cast< int >( std::ceil( wav.mono.size() / wav.rate * fps ) );
		if( !spectrum.empty() )
			return static_cast< int >( spectrum.size() );
		return 0;
	}

	void perFrame( int f )
	{
		for( const auto& track : automation )
			plugin.SetFloatParameter( track.first, valueAt( track.second, f ) );
		const double bpm = hostBpmTrack.empty() ? hostBpm : valueAt( hostBpmTrack, f );
		if( bpm > 0.0 )
			plugin.SetBeatInfo( static_cast< float >( bpm ), 0.0f );

		float bins[ kBins ] = {};
		if( haveWav )
			wav.bins( ( f + 1 ) / fps, bins );
		else if( !spectrum.empty() )
		{
			const auto& row = spectrum[ std::min< size_t >( static_cast< size_t >( f ), spectrum.size() - 1 ) ];
			for( int b = 0; b < kBins; ++b )
				bins[ b ] = row[ static_cast< size_t >( b ) ];
		}
		else if( haveSynth && ( audioUntil <= 0.0 || f / fps < audioUntil ) )
			synth.bins( f, bins );
		for( const auto& track : binTracks )
			bins[ track.first ] = valueAt( track.second, f );
		inject( plugin, bins );
	}
};
} // namespace

int runOut( const RunOptions& o )
{
	if( !openGL() )
		return 1;
	Session     s;
	std::string error;
	if( !s.setUp( o, error ) )
	{
		std::printf( "%s\n", error.c_str() );
		return 1;
	}
	Gl    gl( s.plugin, o.width, o.height );
	Image img;
	for( int f = 0; f < std::max( 1, o.frames ); ++f )
	{
		s.perFrame( f );
		img = gl.frame( f / o.fps, o.repeat );
	}
	if( !writePng( o.outPath, o.width, o.height, img.px ) )
	{
		std::printf( "could not write %s\n", o.outPath.c_str() );
		return 1;
	}
	return 0;
}

int runPipe( const RunOptions& o )
{
	// A reader that hangs up must end the take with exit 1 and a message,
	// not SIGPIPE's silent 141: write() then fails and the loop says so.
	std::signal( SIGPIPE, SIG_IGN );
	if( o.width <= 0 || o.height <= 0 || !( o.fps > 0.0 ) )
	{
		std::fprintf( stderr, "pntest: --pipe needs a positive size and --fps\n" );
		return 1;
	}
	if( !openGL() )
		return 1;
	Session     s;
	std::string error;
	if( !s.setUp( o, error ) )
	{
		std::fprintf( stderr, "pntest: %s\n", error.c_str() );
		return 1;
	}
	// --frames wins; otherwise the audio's own length; otherwise until the
	// reader hangs up.
	const int frames = o.frames > 0 ? o.frames : s.audioFrames();
	if( s.audioFrames() > 0 )
		std::fprintf( stderr, "pntest: %d frames of audio\n", s.audioFrames() );

	int status = 0;
	{
		Gl           gl( s.plugin, o.width, o.height );
		const size_t bytes = static_cast< size_t >( o.width ) * static_cast< size_t >( o.height ) * 4u;
		for( int f = 0; frames <= 0 || f < frames; ++f )
		{
			s.perFrame( f );
			const Image img     = gl.frame( f / o.fps, o.repeat );
			size_t      written = 0;
			while( written < bytes )
			{
				const ssize_t put = write( STDOUT_FILENO, img.px.data() + written, bytes - written );
				if( put <= 0 )
					break;
				written += static_cast< size_t >( put );
			}
			if( written < bytes )
			{
				std::fprintf( stderr, "pntest: the reader hung up after %d frame(s)\n", f );
				status = 1;
				break;
			}
		}
	}
	return status;
}

int main( int argc, char** argv )
{
	RunOptions o;
	bool       framesGiven = false;

	std::map< std::string, std::function< int() > > checks = {
		{ "--timing", runTiming }, { "--onset", runOnset },       { "--prime", runPrime }, { "--pitch", runPitch },
		{ "--ring", runRing },     { "--detected", runDetected }, { "--names", runNames }, { "--list", runList },
		{ "--groove", runGroove }, { "--send", runSend },     { "--osc", runOsc },         { "--follow", runFollow },
		{ "--font", runFont },     { "--grid", runGrid },         { "--bench", runBench },
		{ "--redraw", runRedraw }, { "--hostclock", runHostClock }, { "--glstate", runGLState },
		{ "--diag", runDiag },
	};

	std::string tempoWav;
	double      truth = 0.0, from = 4.0;
	bool        legacy = false;
	for( int a = 1; a < argc; ++a )
	{
		const std::string arg = argv[ a ];
		if( checks.count( arg ) )
			return checks[ arg ]();
		if( arg == "--tempo-wav" && a + 1 < argc )
			tempoWav = argv[ ++a ];
		else if( arg == "--truth" && a + 1 < argc )
			truth = std::atof( argv[ ++a ] );
		else if( arg == "--from" && a + 1 < argc )
			from = std::atof( argv[ ++a ] );
		else if( arg == "--legacy" )
			legacy = true;
		else if( arg == "--out" && a + 1 < argc )
			o.outPath = argv[ ++a ];
		else if( arg == "--size" && a + 1 < argc )
			std::sscanf( argv[ ++a ], "%dx%d", &o.width, &o.height );
		else if( arg == "--width" && a + 1 < argc )
			o.width = std::atoi( argv[ ++a ] );
		else if( arg == "--height" && a + 1 < argc )
			o.height = std::atoi( argv[ ++a ] );
		else if( arg == "--frames" && a + 1 < argc )
		{
			o.frames    = std::atoi( argv[ ++a ] );
			framesGiven = true;
		}
		else if( arg == "--fps" && a + 1 < argc )
			o.fps = std::atof( argv[ ++a ] );
		else if( arg == "--pipe" )
			o.pipe = true;
		else if( arg == "--repeat" && a + 1 < argc )
			o.repeat = std::max( 1, std::atoi( argv[ ++a ] ) );
		else if( arg == "--audio" && a + 1 < argc )
			o.audio = argv[ ++a ];
		else if( arg == "--audio-bpm" && a + 1 < argc )
			o.audioBpm = std::atof( argv[ ++a ] );
		else if( arg == "--audio-until" && a + 1 < argc )
			o.audioUntil = std::atof( argv[ ++a ] );
		else if( arg == "--wav" && a + 1 < argc )
			o.wavPath = argv[ ++a ];
		else if( arg == "--spectrum" && a + 1 < argc )
			o.spectrumPath = argv[ ++a ];
		else if( arg == "--script" && a + 1 < argc )
			o.scriptPath = argv[ ++a ];
		else if( arg == "--host-bpm" && a + 1 < argc )
			o.hostBpm = std::atof( argv[ ++a ] );
		else if( arg == "--set" && a + 1 < argc )
		{
			const std::string kv = argv[ ++a ];
			const size_t      eq = kv.find( '=' );
			if( eq == std::string::npos )
			{
				std::printf( "--set wants Name=value\n" );
				return 1;
			}
			o.sets.emplace_back( kv.substr( 0, eq ), kv.substr( eq + 1 ) );
		}
	}

	if( !tempoWav.empty() )
		return runTempoWav( tempoWav, truth, o.fps, from, legacy );
	if( o.pipe )
	{
		if( !framesGiven )
			o.frames = 0;
		return runPipe( o );
	}
	if( !o.outPath.empty() )
	{
		if( o.audio.empty() )
			o.audio = "beats";
		return runOut( o );
	}

	std::printf( "usage: pntest --timing | --onset | --prime | --pitch | --ring | --detected | --groove\n"
				 "              --send | --follow | --osc | --names | --list | --font | --grid | --bench\n"
				 "              --redraw | --hostclock | --diag | --glstate\n"
				 "       pntest --tempo-wav f.wav [--truth BPM] [--from S] [--fps N] [--legacy]\n"
				 "       pntest --out f.png [--size WxH] [--frames N] [--fps N] [--audio PRESET]\n"
				 "              [--audio-bpm N] [--audio-until S] [--host-bpm N] [--set Name=value ...]\n"
				 "       pntest --pipe [--size WxH | --width W --height H] [--fps N] [--frames N]\n"
				 "              [--audio PRESET | --wav f.wav | --spectrum bins.txt] [--host-bpm N]\n"
				 "              [--script cues.txt] [--set Name=value ...]   raw RGBA on stdout\n"
				 "              [--repeat N]   each instant drawn N times at one host time, as Resolume draws it\n"
				 "       PRESET: silence | noise | tone[:bin] | metronome | beats | sweep | house (--audio-bpm sets their tempo)\n" );
	return 2;
}
