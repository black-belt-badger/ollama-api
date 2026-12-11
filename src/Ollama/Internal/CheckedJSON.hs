{-# LANGUAGE BangPatterns #-}
{-# LANGUAGE NoImplicitPrelude #-}
{-# LANGUAGE OverloadedStrings #-}

module Ollama.Internal.CheckedJSON
  ( validateDocument, decodeChecked, checkStructure, scanNumbers, jsonSpace
  ) where

import Prelude
  ( Bool (True), Char, Either (Left, Right), Int, Maybe (Nothing, Just), String
  , fmap, maxBound, not, otherwise, pure, quot, reverse, show, snd
  , (&&), (.), ($), (||), (==), (/=), (>), (>=), (<=), (+), (-), (*), (++)
  )
import Data.Aeson (Object, Value (Object), eitherDecodeStrict')
import Data.Aeson.Decoding.ByteString (bsToTokens)
import Data.Aeson.Decoding.Tokens
  ( Tokens (TkLit, TkText, TkNumber, TkArrayOpen, TkRecordOpen, TkErr)
  , TkArray (TkItem, TkArrayEnd, TkArrayErr), TkRecord (TkPair, TkRecordEnd, TkRecordErr)
  )
import Data.ByteString (ByteString)
import qualified Data.ByteString as BS (concat, drop, empty, length, take)
import qualified Data.ByteString.Char8 as Char8 (all, dropWhile, pack, takeWhile, uncons)
import qualified Data.Aeson.KeyMap as KeyMap (KeyMap, empty, insert, member)

-- Check the original document before the caller applies its root shape rule.
validateDocument :: ByteString -> Either String (Tokens ByteString String)
validateDocument input = do
  projection <- scanNumbersWith "1" True input
  let tokens = bsToTokens (projectedInput input projection)
  rest <- checkStructure tokens
  if Char8.all jsonSpace rest
    then Right tokens
    else Left "trailing data after JSON document"

-- Preserve numeric types for schema validation. Optional numeric metadata
-- instead sees an unrepresentable nonzero number as null.
decodeChecked :: Bool -> ByteString -> Either String (Value, Maybe Object)
decodeChecked useNumbers input = do
  schema <- scanNumbersWith "1" True input
  let bytes = projectedInput input schema
  _ <- checkStructure (bsToTokens bytes)
  value <- eitherDecodeStrict' bytes
  metadata <- case schema of
    Just _ | useNumbers -> do
      projection <- scanNumbers True input
      projected <- eitherDecodeStrict' (projectedInput input projection)
      case projected of
        Object fields -> Right (Just fields)
        _ -> Right Nothing
    _ -> Right Nothing
  pure (value, metadata)

projectedInput :: ByteString -> Maybe ByteString -> ByteString
projectedInput input Nothing = input
projectedInput _ (Just bytes) = bytes

-- The four whitespace characters admitted by the JSON grammar.
jsonSpace :: Char -> Bool
jsonSpace char = char == ' ' || char == '\t' || char == '\n' || char == '\r'

-- Check one value's structure and return its suffix. Run the lexical number
-- guard first when the tokens come from unchecked input.
checkStructure :: Tokens ByteString String -> Either String ByteString
checkStructure = fmap snd . uniqueKeys 0 maxJsonValues

-- Count raw digits, including leading exponent zeros. Beyond the small
-- integer range, accumulating decimal digits can repeatedly touch all of
-- the coefficient/exponent's limbs. Charge more for longer runs and share
-- the work budget across every number in the document.
maxCoefficientDigits, maxExponentDigits, maxNumericWork :: Int
maxCoefficientDigits = 512
maxExponentDigits = 64
maxNumericWork = 4 * 1024 * 1024

-- This lexical pass runs before even the strict Number field in Aeson's
-- tokens can be forced. Replace only complete JSON number lexemes when a
-- bounded exponent is too wide for Scientific. Exact zero stays zero.
scanNumbers :: Bool -> ByteString -> Either String (Maybe ByteString)
scanNumbers = scanNumbersWith "null"

scanNumbersWith :: ByteString -> Bool -> ByteString -> Either String (Maybe ByteString)
scanNumbersWith nonzero useNumbers input = scan maxNumericWork [] input input
  where
    maxExponent = Char8.pack (show (maxBound - BS.length input - 1))
    work digits = digits * ((digits + 15) `quot` 16)

    scan !remaining chunks pending unscanned =
      let rest = Char8.dropWhile (\c -> c /= '"' && c /= '-' && not (digit c)) unscanned
       in case Char8.uncons rest of
            Nothing -> Right $ case chunks of
              [] -> Nothing
              _ -> Just (BS.concat (reverse (pending : chunks)))
            Just ('"', body) -> scan remaining chunks pending (skipString body)
            Just _ -> do
              (whole, afterWhole) <- digitsWithin maxCoefficientDigits coefficientLimit (skipSign (== '-') rest)
              (fraction, afterFraction) <- case Char8.uncons afterWhole of
                Just ('.', body) -> digitsWithin (maxCoefficientDigits - BS.length whole) coefficientLimit body
                _ -> Right (BS.empty, afterWhole)
              (exponentBytes, after) <- case Char8.uncons afterFraction of
                Just (c, body) | c == 'e' || c == 'E' ->
                  digitsWithin maxExponentDigits exponentLimit (skipSign (\sign -> sign == '+' || sign == '-') body)
                _ -> Right (BS.empty, afterFraction)
              let coefficientDigits = BS.length whole + BS.length fraction
                  exponentDigits = BS.length exponentBytes
                  cost = work coefficientDigits + work exponentDigits
              if cost > remaining
                then exceeded "numeric work" maxNumericWork
                else if useNumbers && tooWide exponentBytes
                  then do
                    checkNumberLexeme rest whole fraction afterWhole after
                    let prefix = BS.take (BS.length pending - BS.length rest) pending
                        replacement = if Char8.all (== '0') whole && Char8.all (== '0') fraction
                             then "0" else nonzero
                    scan (remaining - cost) (replacement : prefix : chunks) after after
                  else scan (remaining - cost) chunks pending after

    -- A replacement must not hide a missing integer or fraction, leading
    -- integer zeros, or a token that continues past the exponent digits.
    checkNumberLexeme rest whole fraction afterWhole after
      | start > 0
      , Just (c, _) <- Char8.uncons (BS.drop (start - 1) input)
      , not (jsonSpace c || c == '[' || c == ',' || c == ':') = invalid
      | BS.length whole == 0 = invalid
      | BS.length whole > 1, Just ('0', _) <- Char8.uncons whole = invalid
      | Just ('.', _) <- Char8.uncons afterWhole, BS.length fraction == 0 = invalid
      | Just (c, _) <- Char8.uncons after
      , not (jsonSpace c || c == ',' || c == ']' || c == '}') = invalid
      | otherwise = Right ()
      where
        start = BS.length input - BS.length rest
        invalid = Left "invalid JSON number"

    -- Only look one digit past the remaining allowance, even for a run
    -- of several million digits. Advance by the accepted run length.
    digitsWithin allowance failure bytes
      | count > allowance = failure
      | otherwise = Right (digits, BS.drop count bytes)
      where
        digits = Char8.takeWhile digit (BS.take (allowance + 1) bytes)
        count = BS.length digits

    coefficientLimit = exceeded "coefficient digit" maxCoefficientDigits
    exponentLimit = exceeded "exponent digit" maxExponentDigits

    tooWide exponentBytes =
      let significant = Char8.dropWhile (== '0') exponentBytes
       in (BS.length significant, significant) > (BS.length maxExponent, maxExponent)

    exceeded name limit = Left ("JSON " ++ name ++ " limit exceeded (" ++ show limit ++ ")")

    skipSign signed bytes = case Char8.uncons bytes of
      Just (first, rest) | signed first -> rest
      _ -> bytes

    skipString body =
      case Char8.uncons (Char8.dropWhile (\c -> c /= '"' && c /= '\\') body) of
        Just ('\\', escaped) -> skipString (BS.drop 1 escaped)
        Just (_, after) -> after
        Nothing -> BS.empty

    digit c = c >= '0' && c <= '9'

-- A root container has depth one. Every JSON value, including a container,
-- spends one unit; object keys and closing delimiters spend none.
maxJsonDepth, maxJsonValues :: Int
maxJsonDepth = 64
maxJsonValues = 262144

-- Inspect decoded keys and bound structural work before building a Value.
-- Carry the remaining budget across siblings, including ignored metadata.
uniqueKeys :: Int -> Int -> Tokens k String -> Either String (Int, k)
uniqueKeys !depth !remaining tokens
  | remaining <= 0 = Left ("JSON value limit exceeded (" ++ show maxJsonValues ++ ")")
  | otherwise = case tokens of
      TkLit _ rest -> Right (remaining - 1, rest)
      TkText _ rest -> Right (remaining - 1, rest)
      TkNumber _ rest -> Right (remaining - 1, rest)
      TkArrayOpen items
        | depth >= maxJsonDepth -> Left ("JSON depth limit exceeded (" ++ show maxJsonDepth ++ ")")
        | otherwise -> uniqueArray (depth + 1) (remaining - 1) items
      TkRecordOpen fields
        | depth >= maxJsonDepth -> Left ("JSON depth limit exceeded (" ++ show maxJsonDepth ++ ")")
        | otherwise -> uniqueRecord (depth + 1) (remaining - 1) KeyMap.empty fields
      TkErr message -> Left message

uniqueArray :: Int -> Int -> TkArray k String -> Either String (Int, k)
uniqueArray !depth !remaining items = case items of
  TkItem value -> do
    (left, rest) <- uniqueKeys depth remaining value
    uniqueArray depth left rest
  TkArrayEnd rest -> Right (remaining, rest)
  TkArrayErr message -> Left message

uniqueRecord :: Int -> Int -> KeyMap.KeyMap () -> TkRecord k String -> Either String (Int, k)
uniqueRecord !depth !remaining !seen fields = case fields of
  TkPair key value
    | KeyMap.member key seen -> Left ("duplicate JSON key: " ++ show key)
    | otherwise -> do
        (left, rest) <- uniqueKeys depth remaining value
        uniqueRecord depth left (KeyMap.insert key () seen) rest
  TkRecordEnd rest -> Right (remaining, rest)
  TkRecordErr message -> Left message
