{-# LANGUAGE NoImplicitPrelude #-}
{-# LANGUAGE OverloadedStrings #-}

module Ollama.Internal.Timestamp
  ( parseInferenceTimestamp, parseZonedTimestamp, parseUTCLocal, checkLeapSecond, checkUTCOffset
  ) where

import Control.Monad (unless, when)
import Data.Aeson.Types (Parser)
import Data.Text (Text)
import qualified Data.Text as Text (all, breakOn, drop, isInfixOf, isPrefixOf, isSuffixOf, length, null, span, take, unpack)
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
  _ <- parseZonedTimestamp timestamp
  pure timestamp

parseZonedTimestamp :: Text -> Parser ZonedTime
parseZonedTimestamp timestamp = do
  let (whole, decimalAndOffset) = Text.span (\c -> c /= '.' && c /= ',') timestamp
  -- A signed extended date and clock with a numeric offset fits in 26 characters.
  unless (Text.length whole <= 26) (fail "invalid wire timestamp")
  bounded <- if Text.null decimalAndOffset
    then pure whole
    else do
      let (digits, offset) = Text.span (\c -> '0' <= c && c <= '9') (Text.drop 1 decimalAndOffset)
      unless (not (Text.null digits) && Text.length offset <= 6) (fail "invalid wire timestamp")
      when (Text.isPrefixOf "T24" (snd (Text.breakOn "T" whole))) $
        unless (Text.all (== '0') digits) (fail "invalid wire end-of-day fraction")
      -- The calendar parser uses picosecond precision and backtracks over digits.
      pure (whole <> "." <> Text.take 12 digits <> offset)
  let calendarInput = Text.unpack bounded
  -- The calendar parser converts offsets without checking their component ranges.
  checkUTCOffset calendarInput
  zonedTime <- if Text.isSuffixOf "Z" bounded
    then parseUTCLocal calendarInput
    else parseFormatExtension zoned (Text.unpack (expandHourOffset bounded))
  checkLeapSecond zonedTime
  pure zonedTime
  where
    zoned format = zonedTimeFormat (calendarFormat format) (timeOfDayFormat format) format

-- time-1.12 requires offset minutes. Match the clock's basic or extended
-- spelling for validation, while keeping the original text in the reply.
expandHourOffset :: Text -> Text
expandHourOffset stamp =
  let clockAndZone = snd (Text.breakOn "T" stamp)
      (clock, zone) = Text.span (\c -> c /= '+' && c /= '-') clockAndZone
      hours = Text.drop 1 zone
  in if Text.length hours == 2 && Text.all (\c -> '0' <= c && c <= '9') hours
       then stamp <> (if Text.isInfixOf ":" clock then ":00" else "00")
       else stamp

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
