{-# LANGUAGE NoImplicitPrelude #-}
{-# LANGUAGE OverloadedStrings #-}

module Ollama.Internal.Timestamp
  ( parseInferenceTimestamp, parseUTCLocal, checkLeapSecond, checkUTCOffset
  ) where

import Control.Monad (unless, when)
import Data.Aeson.Types (Parser)
import Data.Text (Text)
import qualified Data.Text as Text (all, breakOn, drop, isPrefixOf, isSuffixOf, length, null, span, take, unpack)
import Data.Time
  ( LocalTime (localTimeOfDay), TimeOfDay (todSec), ZonedTime (ZonedTime)
  , addDays, localTimeToUTC, toGregorian, utc, utctDay, utctDayTime
  )
import Data.Time.Format.ISO8601
  ( calendarFormat, localTimeFormat, parseFormatExtension, timeOfDayFormat, withUTCDesignator, zonedTimeFormat )
import Prelude
  ( String, fail, not, pure, reverse, snd, ($), (&&), (||), (==), (/=), (>=), (<=), (<>), (<$>) )

parseInferenceTimestamp :: Text -> Parser Text
parseInferenceTimestamp timestamp = do
  let (whole, decimalAndOffset) = Text.span (\c -> c /= '.' && c /= ',') timestamp
  -- A signed extended date and clock with a numeric offset fits in 26 characters.
  unless (Text.length whole <= 26) (fail "invalid created_at timestamp")
  bounded <- if Text.null decimalAndOffset
    then pure whole
    else do
      let (digits, offset) = Text.span (\c -> '0' <= c && c <= '9') (Text.drop 1 decimalAndOffset)
      unless (not (Text.null digits) && Text.length offset <= 6) (fail "invalid created_at timestamp")
      when (Text.isPrefixOf "T24" (snd (Text.breakOn "T" whole))) $
        unless (Text.all (== '0') digits) (fail "invalid created_at end-of-day fraction")
      -- The calendar parser uses picosecond precision and backtracks over digits.
      pure (whole <> "." <> Text.take 12 digits <> offset)
  let calendarInput = Text.unpack bounded
  -- The calendar parser converts offsets without checking their component ranges.
  checkUTCOffset calendarInput
  zonedTime <- if Text.isSuffixOf "Z" bounded
    then parseUTCLocal calendarInput
    else parseFormatExtension zoned calendarInput
  checkLeapSecond zonedTime
  pure timestamp
  where
    zoned format = zonedTimeFormat (calendarFormat format) (timeOfDayFormat format) format

parseUTCLocal :: String -> Parser ZonedTime
parseUTCLocal input =
  (\local -> ZonedTime local utc) <$> parseFormatExtension utcLocal input
  where
    utcLocal format = withUTCDesignator (localTimeFormat (calendarFormat format) (timeOfDayFormat format))

-- The time library converts offsets without checking their component ranges.
checkUTCOffset :: String -> Parser ()
checkUTCOffset input = case reverse input of
  m2 : m1 : ':' : h2 : h1 : sign : _ | offsetSign sign -> checkOffset [h1, h2] [m1, m2]
  m2 : m1 : h2 : h1 : sign : _ | offsetSign sign -> checkOffset [h1, h2] [m1, m2]
  h2 : h1 : sign : _ | offsetSign sign -> checkOffset [h1, h2] "00"
  _ -> pure ()
  where
    offsetSign sign = sign == '+' || sign == '-'
    checkOffset :: String -> String -> Parser ()
    checkOffset hours minutes =
      unless (hours <= "23" && minutes <= "59") (fail "invalid timestamp time zone offset")

checkLeapSecond :: ZonedTime -> Parser ()
checkLeapSecond (ZonedTime local zone) =
  when (todSec (localTimeOfDay local) >= 60) $ do
    let instant = localTimeToUTC zone local
        (_, _, nextDayOfMonth) = toGregorian (addDays 1 (utctDay instant))
    unless (utctDayTime instant >= 86400 && nextDayOfMonth == 1) (fail "invalid timestamp leap second")
