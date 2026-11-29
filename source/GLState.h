#pragma once

#include <FFGLSDK.h>

/**
	The host's GL state, saved on the way in and put back on the way out.

	FFGL asks a plugin to hand the context back as it found it, and Resolume
	renders the rest of the composition with whatever it finds. Up to v0.2.1
	`Render` put things back by hand -- to ZERO and OFF, not to what was
	there: it switched blending off and left it off, left texture unit 0
	active and units 0 and 1 empty, the program and the vertex array
	unbound, the host's framebuffer bound for reading as well as drawing,
	the viewport at the output's size and the unpack alignment at 4,
	whatever the host had set. And it inherited state that eats a draw: a
	scissor box clipped the picture, culling with the host's winding
	dropped the one triangle, and a host's pixel-unpack buffer or row length
	turned the screen and font uploads into reads from somebody else's
	buffer. (The fleet's `HostGLState`; the same lesson in bubble, bassalt
	and their siblings.)

	So this captures what the draw touches, switches off what would eat it
	(blend, depth, scissor, cull; colour writes on; no unpack buffer, tight
	rows), and restores every one of them from its destructor, whichever way
	out the draw takes. Units 0 and 1 are the only texture units the plugin
	binds. `pntest --glstate` dirties all of it, draws, and compares.
*/
namespace pattern
{
class HostGLState
{
public:
	HostGLState()
	{
		glGetIntegerv( GL_VIEWPORT, mViewport );
		glGetIntegerv( GL_DRAW_FRAMEBUFFER_BINDING, &mDrawFbo );
		glGetIntegerv( GL_READ_FRAMEBUFFER_BINDING, &mReadFbo );
		glGetFloatv( GL_COLOR_CLEAR_VALUE, mClear );
		glGetBooleanv( GL_COLOR_WRITEMASK, mColourMask );
		mBlend   = glIsEnabled( GL_BLEND );
		mDepth   = glIsEnabled( GL_DEPTH_TEST );
		mScissor = glIsEnabled( GL_SCISSOR_TEST );
		mCull    = glIsEnabled( GL_CULL_FACE );
		glGetIntegerv( GL_CURRENT_PROGRAM, &mProgram );
		glGetIntegerv( GL_VERTEX_ARRAY_BINDING, &mVao );
		glGetIntegerv( GL_ACTIVE_TEXTURE, &mActive );
		for( int unit = 0; unit < kUnits; ++unit )
		{
			glActiveTexture( static_cast< GLenum >( GL_TEXTURE0 + unit ) );
			glGetIntegerv( GL_TEXTURE_BINDING_2D, &mTexture[ unit ] );
		}
		glActiveTexture( static_cast< GLenum >( mActive ) );
		glGetIntegerv( GL_PIXEL_UNPACK_BUFFER_BINDING, &mUnpackBuffer );
		glGetIntegerv( GL_UNPACK_ALIGNMENT, &mUnpackAlignment );
		glGetIntegerv( GL_UNPACK_ROW_LENGTH, &mUnpackRowLength );
		glGetIntegerv( GL_UNPACK_SKIP_PIXELS, &mUnpackSkipPixels );
		glGetIntegerv( GL_UNPACK_SKIP_ROWS, &mUnpackSkipRows );

		glDisable( GL_BLEND );
		glDisable( GL_DEPTH_TEST );
		glDisable( GL_SCISSOR_TEST );
		glDisable( GL_CULL_FACE );
		glColorMask( GL_TRUE, GL_TRUE, GL_TRUE, GL_TRUE );
		glBindBuffer( GL_PIXEL_UNPACK_BUFFER, 0 );
		glPixelStorei( GL_UNPACK_ROW_LENGTH, 0 );
		glPixelStorei( GL_UNPACK_SKIP_PIXELS, 0 );
		glPixelStorei( GL_UNPACK_SKIP_ROWS, 0 );
	}

	~HostGLState()
	{
		if( !restoreOnExit )
			return;
		glBindVertexArray( static_cast< GLuint >( mVao ) );
		glUseProgram( static_cast< GLuint >( mProgram ) );
		for( int unit = kUnits - 1; unit >= 0; --unit )
		{
			glActiveTexture( static_cast< GLenum >( GL_TEXTURE0 + unit ) );
			glBindTexture( GL_TEXTURE_2D, static_cast< GLuint >( mTexture[ unit ] ) );
		}
		glActiveTexture( static_cast< GLenum >( mActive ) );
		glBindFramebuffer( GL_DRAW_FRAMEBUFFER, static_cast< GLuint >( mDrawFbo ) );
		glBindFramebuffer( GL_READ_FRAMEBUFFER, static_cast< GLuint >( mReadFbo ) );
		glViewport( mViewport[ 0 ], mViewport[ 1 ], mViewport[ 2 ], mViewport[ 3 ] );
		glClearColor( mClear[ 0 ], mClear[ 1 ], mClear[ 2 ], mClear[ 3 ] );
		glColorMask( mColourMask[ 0 ], mColourMask[ 1 ], mColourMask[ 2 ], mColourMask[ 3 ] );
		Set( GL_BLEND, mBlend );
		Set( GL_DEPTH_TEST, mDepth );
		Set( GL_SCISSOR_TEST, mScissor );
		Set( GL_CULL_FACE, mCull );
		glBindBuffer( GL_PIXEL_UNPACK_BUFFER, static_cast< GLuint >( mUnpackBuffer ) );
		glPixelStorei( GL_UNPACK_ALIGNMENT, mUnpackAlignment );
		glPixelStorei( GL_UNPACK_ROW_LENGTH, mUnpackRowLength );
		glPixelStorei( GL_UNPACK_SKIP_PIXELS, mUnpackSkipPixels );
		glPixelStorei( GL_UNPACK_SKIP_ROWS, mUnpackSkipRows );
	}

	HostGLState( const HostGLState& )            = delete;
	HostGLState& operator=( const HostGLState& ) = delete;

	/// False: leave the state as the draw left it -- the --glstate negative
	/// control (Renderer::debugLeakGLState). Never cleared in the plugin.
	bool restoreOnExit = true;

private:
	static constexpr int kUnits = 2;

	static void Set( GLenum cap, GLboolean on )
	{
		if( on )
			glEnable( cap );
		else
			glDisable( cap );
	}

	GLint     mViewport[ 4 ] = {};
	GLint     mDrawFbo = 0, mReadFbo = 0;
	GLfloat   mClear[ 4 ] = {};
	GLboolean mColourMask[ 4 ] = { GL_TRUE, GL_TRUE, GL_TRUE, GL_TRUE };
	GLboolean mBlend = GL_FALSE, mDepth = GL_FALSE, mScissor = GL_FALSE, mCull = GL_FALSE;
	GLint     mProgram = 0, mVao = 0, mActive = GL_TEXTURE0;
	GLint     mTexture[ kUnits ] = {};
	GLint     mUnpackBuffer = 0, mUnpackAlignment = 4, mUnpackRowLength = 0, mUnpackSkipPixels = 0, mUnpackSkipRows = 0;
};

} // namespace pattern
