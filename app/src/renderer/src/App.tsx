import { Suspense, lazy, useEffect, useRef, useState } from 'react'
import { AppScreen } from '../../shared/ipc'
import { Home } from './components/home/Home'

const Onboarding = lazy(() =>
  import('./components/onboarding/Onboarding').then((m) => ({ default: m.Onboarding }))
)

function resolveInitialScreen(): AppScreen {
  const screenParam = new URLSearchParams(window.location.search).get('screen')
  return screenParam === 'home' ? 'home' : 'onboarding'
}

export default function App() {
  const [screen, setScreen] = useState<AppScreen>(resolveInitialScreen)
  const [isTransitioningToHome, setIsTransitioningToHome] = useState(false)
  const transitionTimerRef = useRef<number | null>(null)

  useEffect(() => {
    const syncActivity = (active: boolean) => {
      document.documentElement.classList.toggle('window-inactive', !active)
    }

    const handleVisibility = () => {
      syncActivity(!document.hidden && document.hasFocus())
    }
    const handleFocus = () => syncActivity(!document.hidden)
    const handleBlur = () => syncActivity(false)

    syncActivity(!document.hidden && document.hasFocus())
    window.addEventListener('focus', handleFocus)
    window.addEventListener('blur', handleBlur)
    document.addEventListener('visibilitychange', handleVisibility)
    const unsubscribeActivity = window.gmac?.onWindowActivity?.((active) => {
      syncActivity(active && !document.hidden)
    })

    return () => {
      window.removeEventListener('focus', handleFocus)
      window.removeEventListener('blur', handleBlur)
      document.removeEventListener('visibilitychange', handleVisibility)
      unsubscribeActivity?.()
      if (transitionTimerRef.current !== null) {
        window.clearTimeout(transitionTimerRef.current)
      }
    }
  }, [])

  const handleOnboardingComplete = () => {
    const prefersReducedMotion = window.matchMedia('(prefers-reduced-motion: reduce)').matches
    setScreen('home')

    if (prefersReducedMotion) {
      setIsTransitioningToHome(false)
      return
    }

    setIsTransitioningToHome(true)
    if (transitionTimerRef.current !== null) {
      window.clearTimeout(transitionTimerRef.current)
    }
    transitionTimerRef.current = window.setTimeout(() => {
      setIsTransitioningToHome(false)
      transitionTimerRef.current = null
    }, 660)
  }

  const handleOpenOnboarding = () => {
    if (transitionTimerRef.current !== null) {
      window.clearTimeout(transitionTimerRef.current)
      transitionTimerRef.current = null
    }
    setIsTransitioningToHome(false)
    setScreen('onboarding')
  }

  return (
    <div className="relative h-screen w-full overflow-hidden bg-white">
      {screen === 'home' && (
        <div className={isTransitioningToHome ? 'animate-home-enter h-full w-full' : 'h-full w-full'}>
          <Home
            enteredFromOnboarding={isTransitioningToHome}
            onOpenOnboarding={handleOpenOnboarding}
          />
        </div>
      )}

      {(screen === 'onboarding' || isTransitioningToHome) && (
        <div
          className={
            isTransitioningToHome
              ? 'animate-onboarding-exit pointer-events-none absolute inset-0 z-40'
              : 'h-full w-full'
          }
          aria-hidden={isTransitioningToHome}
        >
          <Suspense fallback={null}>
            <Onboarding onComplete={handleOnboardingComplete} />
          </Suspense>
        </div>
      )}
    </div>
  )
}
