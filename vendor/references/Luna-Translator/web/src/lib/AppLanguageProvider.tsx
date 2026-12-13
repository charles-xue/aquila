import { createContext, useContext, useEffect, useState, type ReactNode } from 'react'
import { getAppLanguage, setAppLanguage, translateUiLabel, type AppLanguage } from './i18n'

type AppLanguageContextValue = {
  language: AppLanguage
  setLanguage: (language: AppLanguage) => void
  translate: (source: string) => string
}

const AppLanguageContext = createContext<AppLanguageContextValue | null>(null)

export function AppLanguageProvider({
  children,
  initialLanguage,
}: {
  children: ReactNode
  initialLanguage?: AppLanguage
}) {
  const [language, setLanguageState] = useState(initialLanguage ?? getAppLanguage)

  useEffect(() => {
    document.documentElement.lang = language
  }, [language])

  function changeLanguage(nextLanguage: AppLanguage) {
    setAppLanguage(nextLanguage)
    setLanguageState(nextLanguage)
  }

  const value = {
    language,
    setLanguage: changeLanguage,
    translate: (source: string) => translateUiLabel(source, language),
  }

  return <AppLanguageContext.Provider value={value}>{children}</AppLanguageContext.Provider>
}

export function useAppLanguage() {
  const context = useContext(AppLanguageContext)
  if (!context) throw new Error('useAppLanguage must be used within AppLanguageProvider')
  return context
}
