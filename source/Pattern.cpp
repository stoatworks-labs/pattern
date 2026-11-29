#include "Pattern.h"

#include "ArenaPresets.h"

#include <algorithm>
#include <atomic>
#include <chrono>
#include <cmath>
#include <cstdio>
#include <cstring>

#include "Diag.h"

namespace pattern
{
static_assert( kAboutLast + 1 - kAboutFirst == stoatworks::about::kParamCount,
			   "the About block's size changed with the generated header -- "
			   "add or remove a PT_ABOUT_BUTTON_n to match (and know that the "
			   "Tempo Out ids after it move with it)" );
static_assert( PT_SEND_TEMPO == 23 && PT_HIDE_SCREEN == 27 && PT_COUNT_ == 28,
			   "a released or Tempo Out parameter id moved -- FFGL addresses "
			   "parameters by index; append, never renumber" );

namespace
{
/// Turn a normalised option parameter back into an index. Resolume hands
/// option parameters back as the element *value*, which for these is the
/// index already, but a host that normalises would give 0..1 -- so both are
/// accepted and clamped. Getting this wrong silently selects mode 0 for ever.
int ToOption( float v, int count )
{
	if( count <= 1 )
		return 0;
	int i = ( v <= 1.0f && count > 2 && v != std::floor( v ) )
				? static_cast< int >( v * static_cast< float >( count - 1 ) + 0.5f )
				: static_cast< int >( v + 0.5f );
	return std::min( std::max( i, 0 ), count - 1 );
}

bool Bool( float v )
{
	return v > 0.5f;
}
} // namespace

namespace
{
// The preset installer logs once, from the first constructor in Resolume, which
// can come before InitGL has opened the log: open it here (idempotent, and
// mkdir(2) rather than a shell) rather than lose the line.
void presetLog( const std::string& message )
{
	pattern::diag::init();
	pattern::diag::info( message );
}
} // namespace

PatternPlugin::PatternPlugin()
{
	static std::atomic< int > sNextInstance{ 1 };
	mInstanceId = sNextInstance.fetch_add( 1 );
	mTag        = "[" + std::to_string( mInstanceId ) + "] ";
	mSender.SetInstance( mInstanceId );

	// A source: no inputs at all. Resolume decides where a plugin appears in
	// its browser from this and nothing else.
	SetMinInputs( 0 );
	SetMaxInputs( 0 );

	auto group = [ this ]( unsigned int from, unsigned int to, const char* name ) {
		for( unsigned int i = from; i <= to; ++i )
			SetParamGroup( i, name );
	};
	auto option = [ this ]( unsigned int id, const char* name, std::initializer_list< const char* > elements,
							float def ) {
		SetOptionParamInfo( id, name, static_cast< unsigned int >( elements.size() ), def );
		unsigned int i = 0;
		for( const char* e : elements )
		{
			SetParamElementInfo( id, i, e, static_cast< float >( i ) );
			++i;
		}
		mParams[ id ] = def;
	};
	auto boolean = [ this ]( unsigned int id, const char* name, bool def ) {
		SetParamInfo( id, name, FF_TYPE_BOOLEAN, def );
		mParams[ id ] = def ? 1.0f : 0.0f;
	};
	auto standard = [ this ]( unsigned int id, const char* name, float def ) {
		SetParamInfo( id, name, FF_TYPE_STANDARD, def );
		mParams[ id ] = def;
	};
	auto integer = [ this ]( unsigned int id, const char* name, int def, int lo, int hi ) {
		// FF_TYPE_INTEGER is exempt from the 0..1 clamp, so a count can be
		// declared as the count it is.
		SetParamInfo( id, name, FF_TYPE_INTEGER, static_cast< float >( def ) );
		SetParamRange( id, static_cast< float >( lo ), static_cast< float >( hi ) );
		mParams[ id ] = static_cast< float >( def );
	};

	// Declaration order is the order the host draws these, and SetParamGroup
	// collapses runs -- so an id moved out of its run splits its group in two.

	// -- Clock -----------------------------------------------------------------
	option( PT_TEMPO_SOURCE, "Tempo Source", { "Host", "Detected", "Manual" }, 0.0f );
	standard( PT_BPM, "BPM", kBpmDefault );
	integer( PT_SPEED, "Speed", kSpeedDefault, kSpeedMin, kSpeedMax );
	standard( PT_SWING, "Swing", 0.0f );
	option( PT_ROWS, "Rows", { "64", "32" }, 0.0f );
	boolean( PT_KEEP, "Keep Notes", false );
	group( PT_TEMPO_SOURCE, PT_KEEP, "Clock" );

	// -- Listening -------------------------------------------------------------
	option( PT_CHANNELS, "Channels", { "4", "8" }, 0.0f );
	option( PT_BIN_LAW, "Bin Law", { "Linear", "Log" }, 0.0f );
	option( PT_BIN_VALUE, "Bin Value", { "Magnitude", "Power" }, 0.0f );
	standard( PT_SENSITIVITY, "Sensitivity", kSensitivityDefault );
	standard( PT_BAND_SPLIT, "Band Split", kBandSplitDefault );
	boolean( PT_FOLD, "Fold Octaves", true );
	// Declared with a real element list so the host knows how many bins to
	// fill. It is the only parameter here the operator does not set.
	SetBufferParamInfo( PT_AUDIO, "Audio", bands::kBins, FF_USAGE_FFT );
	for( int i = 0; i < bands::kBins; ++i )
		SetParamElementInfo( PT_AUDIO, i, "", 0.0f );
	group( PT_CHANNELS, PT_AUDIO, "Listening" );

	// -- Display ---------------------------------------------------------------
	option( PT_THEME, "Theme", { "Grey", "Blue", "Green" }, 0.0f );
	integer( PT_ROWS_VISIBLE, "Rows Visible", kRowsVisibleDefault, kRowsVisibleMin, kRowsVisibleMax );
	boolean( PT_SHOW_VU, "Show VU", true );
	boolean( PT_SHOW_EFFECTS, "Show Effects", true );
	integer( PT_SCALE, "Scale", kScaleDefault, kScaleMin, kScaleMax );
	group( PT_THEME, PT_SCALE, "Display" );

	// -- About -----------------------------------------------------------------
	SetParamInfo( PT_ABOUT_TEXT, "About", FF_TYPE_TEXT, stoatworks::about::defaultText() );
	{
		FFUInt32 aboutId = PT_ABOUT_TEXT + 1;
		for( const auto& b : stoatworks::about::buttons() )
			SetParamInfo( aboutId++, b.label, FF_TYPE_EVENT, false );
	}
	group( kAboutFirst, kAboutLast, "About" );

	// -- Tempo Out -------------------------------------------------------------
	// Appended after About so that no released id moves (Controls.h). Its own
	// group name: a run sharing an existing group's name would draw a second
	// header with that name.
	boolean( PT_SEND_TEMPO, "Send Tempo", false );
	integer( PT_OSC_PORT, "OSC Port", kOscPortDefault, kOscPortMin, kOscPortMax );
	integer( PT_DEFAULT_BPM, "Default BPM", kDefaultBpmDefault, kDefaultBpmMin, kDefaultBpmMax );
	option( PT_WHEN_LOST, "When Lost", { "Hold", "Default" }, 0.0f );
	boolean( PT_HIDE_SCREEN, "Hide Screen", false );
	group( PT_SEND_TEMPO, PT_HIDE_SCREEN, "Tempo Out" );

	mTracker.SetSettings( CurrentSettings() );

	// Resolume's own preset menu: write the bundled presets into its preset
	// folder before Arena reads it. Once per process; nothing outside Resolume.
	stoatworks::arena_presets::installBundled( &presetLog );
}

FFResult PatternPlugin::InitGL( const FFGLViewportStruct* vp )
{
	if( mGlReady )
		return CFFGLPlugin::InitGL( vp );

	diag::init();
	auto glString = []( GLenum name ) {
		const GLubyte* s = glGetString( name );
		return s != nullptr ? std::string( reinterpret_cast< const char* >( s ) ) : std::string( "?" );
	};
	diag::info( mTag + "GL vendor=" + glString( GL_VENDOR ) + " renderer=" + glString( GL_RENDERER ) +
				" version=" + glString( GL_VERSION ) );

	if( !mRenderer.InitGL() )
	{
		diag::error( mTag + "InitGL failed: " + mRenderer.Note() );
		return FF_FAIL;
	}
	mGlReady = true;
	return CFFGLPlugin::InitGL( vp );
}

FFResult PatternPlugin::DeInitGL()
{
	mRenderer.DeInitGL();
	mGlReady = false;
	return FF_SUCCESS;
}

FFResult PatternPlugin::SetTime( double time )
{
	mHostTimeSeen = true;
	mHostTime     = time;
	return CFFGLPlugin::SetTime( time );
}

void PatternPlugin::SetBeatInfo( float bpm, float barPhase )
{
	CFFGLPlugin::SetBeatInfo( bpm, barPhase );
	if( bpm > 0.0f && std::isfinite( bpm ) )
	{
		mHostBpm     = bpm;
		mHostBpmSeen = true;
	}
}

void PatternPlugin::SetSampleRate( unsigned int sampleRate )
{
	CFFGLPlugin::SetSampleRate( sampleRate );
	if( sampleRate >= 8000 && sampleRate <= 384000 )
		mSampleRate = sampleRate;
}

FFResult PatternPlugin::SetFloatParameter( unsigned int index, float value )
{
	if( index >= PT_COUNT_ )
		return FF_FAIL;
	if( IsAbout( index ) )
		return stoatworks::about::handleParam( index - kAboutFirst, value ) ? FF_SUCCESS : FF_FAIL;
	mParams[ index ] = value;
	return FF_SUCCESS;
}

float PatternPlugin::GetFloatParameter( unsigned int index )
{
	return index < PT_COUNT_ ? mParams[ index ] : 0.0f;
}

FFResult PatternPlugin::SetTextParameter( unsigned int index, const char* value )
{
	// Must return FF_SUCCESS for the About block, or no host can instantiate
	// the plugin at all: the base class fails an unknown text parameter, and
	// a host that sets one during instantiation treats that as the plugin
	// refusing to load.
	(void)value;
	if( index == PT_ABOUT_TEXT )
		return FF_SUCCESS;
	return FF_FAIL;
}

char* PatternPlugin::GetTextParameter( unsigned int index )
{
	if( index == PT_ABOUT_TEXT )
	{
		static const std::string text = stoatworks::about::textParam( 0 );
		return const_cast< char* >( text.c_str() );
	}
	return const_cast< char* >( "" );
}

int PatternPlugin::OptionIndex( unsigned int param, int count ) const
{
	return ToOption( mParams[ param ], count );
}

int PatternPlugin::Int( unsigned int param, int lo, int hi ) const
{
	return std::min( std::max( static_cast< int >( std::lround( mParams[ param ] ) ), lo ), hi );
}

TrackerSettings PatternPlugin::CurrentSettings() const
{
	TrackerSettings s;
	s.tempoSource = OptionIndex( PT_TEMPO_SOURCE, kTempoSourceCount );
	s.manualBpm   = BpmFromControl( mParams[ PT_BPM ] );
	s.hostBpm     = mHostBpm;
	s.speed       = Int( PT_SPEED, kSpeedMin, kSpeedMax );
	s.swing       = SwingFromControl( mParams[ PT_SWING ] );
	s.rows        = OptionIndex( PT_ROWS, 2 ) == 1 ? 32 : 64;
	s.keep        = Bool( mParams[ PT_KEEP ] );
	s.channels    = OptionIndex( PT_CHANNELS, 2 ) == 1 ? 8 : 4;
	s.binLaw      = OptionIndex( PT_BIN_LAW, kBinLawCount );
	s.binValue    = OptionIndex( PT_BIN_VALUE, kBinValueCount );
	s.ratio       = ThresholdRatio( mParams[ PT_SENSITIVITY ] );
	s.gamma       = SplitExponent( mParams[ PT_BAND_SPLIT ] );
	s.fold        = Bool( mParams[ PT_FOLD ] );
	s.sampleRate  = mSampleRate;
	s.fallbackBpm = Int( PT_DEFAULT_BPM, kDefaultBpmMin, kDefaultBpmMax );
	s.whenLost    = OptionIndex( PT_WHEN_LOST, kWhenLostCount );
	return s;
}

DisplaySettings PatternPlugin::CurrentDisplay() const
{
	DisplaySettings d;
	d.rowsVisible = Int( PT_ROWS_VISIBLE, kRowsVisibleMin, kRowsVisibleMax );
	d.showVu      = Bool( mParams[ PT_SHOW_VU ] );
	d.showEffects = Bool( mParams[ PT_SHOW_EFFECTS ] );
	d.status      = TempoOutStatus();
	return d;
}

char* PatternPlugin::GetParameterDisplay( unsigned int index )
{
	char buffer[ 48 ] = {};
	if( index == PT_BPM )
		std::snprintf( buffer, sizeof( buffer ), "%.1f BPM", BpmFromControl( mParams[ PT_BPM ] ) );
	else if( index < PT_COUNT_ && ( GetParamType( index ) == FF_TYPE_TEXT || GetParamType( index ) == FF_TYPE_FILE ) )
		return GetTextParameter( index );
	else
		// What the SDK's default would show (std::to_string of the float),
		// without going through it: it dereferences m_pPlugin, which is null
		// outside a host, and an offline harness would crash.
		std::snprintf( buffer, sizeof( buffer ), "%f", static_cast< double >( index < PT_COUNT_ ? mParams[ index ] : 0.0f ) );
	mDisplay = buffer;
	return const_cast< char* >( mDisplay.c_str() );
}

bool PatternPlugin::TempoOutHolding() const
{
	// Under Hold, with no confirmed tempo for what is playing now, nothing
	// new is sent whatever the sender last did -- and whatever Tempo Source
	// says, which only decides the row clock.
	if( debugSenderOnlyStatus || mTracker.TempoCurrent() )
		return false;
	if( OptionIndex( PT_WHEN_LOST, kWhenLostCount ) != 0 )
		return false;
	const TempoSender::State s = mSender.GetState();
	return s != TempoSender::State::NotOwner && s != TempoSender::State::Failed && s != TempoSender::State::Off;
}

std::string PatternPlugin::TempoOutStatus() const
{
	if( !Bool( mParams[ PT_SEND_TEMPO ] ) )
		return std::string();
	char value[ 16 ] = {};
	std::snprintf( value, sizeof( value ), "%.1f", mSender.LastSent() );
	const std::string port = std::to_string( Int( PT_OSC_PORT, kOscPortMin, kOscPortMax ) ) + " ";
	if( TempoOutHolding() )
		return port + "HOLD";
	// `?` after the value: it is not a tempo the detector hears now -- Default
	// BPM, or a confirmed tempo the detector no longer agrees with.
	const std::string shown = value + std::string( debugSenderOnlyStatus || mTracker.TempoCurrent() ? "" : "?" );
	switch( mSender.GetState() )
	{
	case TempoSender::State::Off:
	case TempoSender::State::Waiting: return port + "WAITING";
	case TempoSender::State::Sent: return port + shown + " SENT";
	case TempoSender::State::Taken: return port + shown + " OK";
	case TempoSender::State::NotTaken: return port + shown + " NOT TAKEN";
	case TempoSender::State::Overridden: return port + shown + ( debugSenderOnlyStatus ? " OK" : " OVERRIDDEN" );
	case TempoSender::State::Failed: return port + "SEND FAILED";
	case TempoSender::State::NotOwner: return port + "ANOTHER SENDS";
	}
	return std::string();
}

void PatternPlugin::StepTempoSend( double wallSeconds )
{
	const bool enabled = Bool( mParams[ PT_SEND_TEMPO ] );
	const int  port    = Int( PT_OSC_PORT, kOscPortMin, kOscPortMax );
	if( enabled && port != mOscPort )
	{
		// A new port is a new listener: say it again there.
		mUdp.Close();
		mSender.Forget();
		mOscPort = port;
	}

	const TempoSender::Sink sink = tempoSinkForTest ? tempoSinkForTest : TempoSender::Sink( [ this, port ]( double bpm ) {
		const float value = static_cast< float >( bpm );
		return mUdp.Send( port, debugPlainFloat ? osc::PlainFloat( osc::kTempoAddress, value )
												: osc::AbsoluteFloat( osc::kTempoAddress, value ) );
	} );
	mSender.Step( enabled, mTracker.TempoTarget(), mTracker.TempoLive(), mHostBpm, mHostBpmSeen, wallSeconds, sink );

	if( !enabled )
	{
		mUdp.Close();
		mOscPort = 0;
	}
	mTempoOutUsed = mTempoOutUsed || enabled;
	if( !mTempoOutUsed )
		return;

	// The log, on transitions only. These are the sentences an operator
	// needs when the composition's tempo is not following.
	char value[ 16 ] = {};
	std::snprintf( value, sizeof( value ), "%.1f", mSender.LastSent() );
	const std::string where = "127.0.0.1:" + std::to_string( port );
	std::string       line;
	if( TempoOutHolding() )
	{
		const char* why = mTracker.TempoLive() ? "the detector no longer agrees with the confirmed tempo"
						  : mTracker.TempoLost() ? "the confirmed tempo is lost (silence, or no confirmation for 8 s)"
												 : "nothing confirmed yet";
		line = std::string( "tempo out: HOLD -- " ) + why +
			   "; When Lost is Hold, so nothing is sent and Resolume keeps its tempo. Tempo Source = Detected shows "
			   "what the detector hears in the header (BPM n?)";
		diag::stateChanged( mTag + "tempo out", mTag + line );
		return;
	}
	switch( mSender.GetState() )
	{
	case TempoSender::State::Off: line = "tempo out: off"; break;
	case TempoSender::State::Waiting: line = "tempo out: on, waiting to send"; break;
	case TempoSender::State::Sent: line = std::string( "tempo out: sent " ) + value + " BPM to " + where; break;
	case TempoSender::State::Taken: line = std::string( "tempo out: Resolume's tempo is " ) + value + " BPM"; break;
	case TempoSender::State::Overridden:
		line = std::string( "tempo out: Resolume took " ) + value +
			   " BPM and its tempo was then changed elsewhere (by hand, Ableton Link or another controller); that "
			   "stays until the detected tempo moves 0.5 BPM";
		break;
	case TempoSender::State::NotTaken:
		line = std::string( "tempo out: Resolume's tempo did not become " ) + value + " BPM after " +
			   std::to_string( 1 + TempoSender::kMaxResends ) + " sends to " + where +
			   " -- is OSC Input switched on in Resolume (Preferences > OSC), on port " + std::to_string( port ) + "?";
		break;
	case TempoSender::State::Failed: line = "tempo out: could not send to " + where + ": " + mUdp.Error(); break;
	case TempoSender::State::NotOwner:
		line = "tempo out: another SW Pattern is already sending the tempo; this one stays quiet";
		break;
	}
	diag::stateChanged( mTag + "tempo out", mTag + line );
}

int PatternPlugin::ReadSpectrum( float* bins, int capacity ) const
{
	const ParamInfo* info = FindParamInfo( PT_AUDIO );
	if( info == nullptr )
		return 0;
	const int n = std::min( capacity, static_cast< int >( info->elements.size() ) );
	for( int i = 0; i < n; ++i )
		bins[ i ] = info->elements[ static_cast< size_t >( i ) ].value;
	return n;
}

double PatternPlugin::TickClock()
{
	mClock.Tick( mHostTime, mHostTimeSeen );
	return mClock.Seconds();
}

bool PatternPlugin::AdvanceUnlessRepeat( double hostSeconds )
{
	// In host units until the unit is decided: a repeat restates the time
	// exactly, and a real frame moves it by far more than kRepeatSeconds in
	// either unit.
	if( !debugNoRepeatGuard && mHostTimeSeen && mAdvancedHostTime >= 0.0 )
	{
		const double unit  = mClock.Scale() != 0.0 ? mClock.Scale() : 1.0;
		const double moved = ( mHostTime - mAdvancedHostTime ) * unit;
		if( moved >= 0.0 && moved < kRepeatSeconds && ++mRepeatRun <= kMaxRepeats )
			return false;
	}
	mRepeatRun        = 0;
	mAdvancedHostTime = mHostTimeSeen ? mHostTime : -1.0;
	Advance( hostSeconds );
	return true;
}

void PatternPlugin::Advance( double hostSeconds )
{
	mTracker.SetSettings( CurrentSettings() );
	float     bins[ bands::kBins ] = {};
	const int n                    = ReadSpectrum( bins, bands::kBins );
	mTracker.Frame( hostSeconds, bins, n );
}

Screen PatternPlugin::BuildScreen() const
{
	return Compose( mTracker, CurrentDisplay() );
}

Layout PatternPlugin::LayoutFor( int width, int height ) const
{
	return pattern::LayoutFor( BuildScreen(), width, height, Int( PT_SCALE, kScaleMin, kScaleMax ) );
}

FFResult PatternPlugin::ProcessOpenGL( ProcessOpenGLStruct* pGL )
{
	if( pGL == nullptr || !mGlReady )
		return FF_FAIL;

	const double seconds = TickClock();
	diag::stateChanged( mTag + "clock", mTag + "host clock is " + mClock.Unit() );

	const int width  = static_cast< int >( currentViewport.width );
	const int height = static_cast< int >( currentViewport.height );
	if( width <= 0 || height <= 0 )
		return FF_SUCCESS;

	// Resolume draws each instant two or more times -- preview, output,
	// thumbnails -- restating the same SetTime. Stepping the tracker on each
	// was harmless for the VU and the floors (functions of time) but not for
	// two things: the repeat read no change since the draw before it and
	// became the frame the onset detector's rising-edge test compared the
	// next one with (a sound whose flux stays up past the 50 ms refractory --
	// an attack the FFT's window smears over three 50 fps frames -- fired
	// again, or early), and a tempo the detector published on the first draw
	// re-anchored the row clock on the second, a frame early, so notes
	// landed a row away. A repeat now advances nothing (`pntest --redraw`).
	AdvanceUnlessRepeat( seconds );

	// Tempo Out runs on the real clock, not the host's: a looping clip sends
	// the host's time backwards, and "one send a second" must not.
	{
		using namespace std::chrono;
		StepTempoSend( duration_cast< duration< double > >( steady_clock::now().time_since_epoch() ).count() );
	}

	// A pattern that never fills is the commonest support question there
	// is, and from the front it is indistinguishable from a broken plugin.
	{
		float bins[ bands::kBins ] = {};
		const int n = ReadSpectrum( bins, bands::kBins );
		bool any = false;
		for( int i = 0; i < n; ++i )
			any = any || bins[ i ] > 1e-6f;
		diag::stateChanged( mTag + "audio", mTag + ( any ? "audio present on the layer"
														  : "no audio on this layer -- every FFT bin is zero" ) );
		const TrackerSettings& ts = mTracker.Settings();
		const char* detected = ts.tempoSource != 1       ? ""
							   : mTracker.TempoLive()    ? " (detected, confirmed and live)"
							   : mTracker.TempoLost()    ? " (detected, lost)"
							   : mTracker.TempoSettled() ? " (detected, not confirmed yet)"
														 : " (detected, not settled)";
		diag::stateChanged( mTag + "tempo", mTag + "tempo source " + std::to_string( ts.tempoSource ) + ", " +
												std::to_string( static_cast< int >( std::lround( mTracker.Bpm() ) ) ) +
												" BPM" + detected + ", speed " + std::to_string( ts.speed ) );
	}

	// Hide Screen: everything above still runs -- the listening, the clock,
	// Tempo Out -- and the layer gets a transparent frame.
	if( Bool( mParams[ PT_HIDE_SCREEN ] ) )
	{
		mRenderer.Clear( width, height, pGL->HostFBO );
		return FF_SUCCESS;
	}

	const Screen screen = BuildScreen();
	const Layout layout = pattern::LayoutFor( screen, width, height, Int( PT_SCALE, kScaleMin, kScaleMax ) );
	mRenderer.Draw( screen, layout, PaletteFor( OptionIndex( PT_THEME, kThemeCount ) ), width, height, pGL->HostFBO,
					debugFractionalScale );
	return FF_SUCCESS;
}

} // namespace pattern
