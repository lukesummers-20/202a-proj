module i2c_master (
    input  logic       clk,     // system clock
    input  logic       rst,     // active-high synchronous reset
    input  logic       cyc_i,   // bus cycle valid
    input  logic       stb_i,   // bus strobe
    input  logic       we_i,    // 1 = write, 0 = read
    input  logic [2:0] adr_i,   // register address
    input  logic [7:0] dat_i,   // write data
    output logic [7:0] dat_o,   // read data
    output logic       ack_o,   // bus acknowledge
    output logic       inta_o,  // interrupt request
    input  logic       scl_i,   // I2C clock line as seen on the bus
    output logic       scl_o,   // 0 = this device pulls the clock line low, 1 = released
    input  logic       sda_i,   // I2C data line as seen on the bus
    output logic       sda_o    // 0 = this device pulls the data line low, 1 = released
);

  typedef enum logic [3:0] {
    ST_IDLE  = 4'd0,
    ST_HOLD  = 4'd1,
    ST_STA_A = 4'd2,
    ST_STA_B = 4'd3,
    ST_STA_C = 4'd4,
    ST_STA_D = 4'd5,
    ST_BYTE  = 4'd6,
    ST_STO_A = 4'd7,
    ST_STO_B = 4'd8,
    ST_STO_C = 4'd9
  } state_t;

  state_t      state;
  logic [15:0] prer;
  logic        en, ien;
  logic [7:0]  txr, txsh, rxr, rsh;
  logic [15:0] cnt;
  logic [1:0]  q;
  logic [3:0]  nbit;
  logic        c_wr, c_rd, c_sto, c_ack;
  logic        if_r, al, rxack, busy, sda_q;

  // combinational helper signals
  logic eng, wait_hi, adv, last, ph_end;
  logic acc, wr_cr, iack_w, go, in_cmd, stop_seen, chk, al_hit, al_ev, cmpl;
  logic scl_n, sda_n;

  always_comb begin
    // engine active (a command is in progress, bus held or being driven)
    eng      = (state != ST_IDLE) && (state != ST_HOLD);
    // high phases that wait for the actual rising edge of scl_i (clock stretching)
    wait_hi  = (state == ST_STA_B) || (state == ST_STO_B) ||
               ((state == ST_BYTE) && (q == 2'd1));
    adv      = wait_hi ? scl_i : 1'b1;
    last     = (cnt == prer);
    ph_end   = eng && adv && last;

    // bus access
    acc      = cyc_i & stb_i & ~ack_o;
    wr_cr    = acc & we_i & (adr_i == 3'd4);
    iack_w   = wr_cr & dat_i[0];
    go       = wr_cr & en & (dat_i[7] | dat_i[6] | dat_i[5] | dat_i[4]) & ~eng;

    // outputs of the bit engine (function of state only)
    case (state)
      ST_IDLE: begin scl_n = 1'b1; sda_n = 1'b1; end
      ST_HOLD: begin scl_n = 1'b0; sda_n = 1'b1; end
      ST_STA_A: begin scl_n = 1'b0; sda_n = 1'b1; end
      ST_STA_B: begin scl_n = 1'b1; sda_n = 1'b1; end
      ST_STA_C: begin scl_n = 1'b1; sda_n = 1'b0; end
      ST_STA_D: begin scl_n = 1'b0; sda_n = 1'b0; end
      ST_BYTE: begin
        scl_n = (q == 2'd1) || (q == 2'd2);
        if (c_wr && (nbit != 4'd8))      sda_n = txsh[7];
        else if (c_rd && (nbit == 4'd8)) sda_n = c_ack;
        else                             sda_n = 1'b1;
      end
      ST_STO_A: begin scl_n = 1'b0; sda_n = 1'b0; end
      ST_STO_B: begin scl_n = 1'b1; sda_n = 1'b0; end
      ST_STO_C: begin scl_n = 1'b1; sda_n = 1'b1; end
      default:  begin scl_n = 1'b1; sda_n = 1'b1; end
    endcase
    scl_o = scl_n;
    sda_o = sda_n;

    // arbitration
    in_cmd     = eng && (state != ST_STO_A) && (state != ST_STO_B) && (state != ST_STO_C);
    stop_seen  = scl_i & ~sda_q & sda_i;     // STOP on bus while not generating one
    chk        = (c_wr && (nbit != 4'd8)) || (c_rd && (nbit == 4'd8));
    al_hit     = (state == ST_BYTE) && (q == 2'd1) && ph_end && chk && sda_o && ~sda_i;
    al_ev      = (in_cmd && stop_seen) || al_hit;

    // command completion
    cmpl = (~al_ev) &&
           (((state == ST_STA_D) && ph_end && ~c_wr && ~c_rd && ~c_sto) ||
            ((state == ST_BYTE) && (q == 2'd3) && ph_end && (nbit == 4'd8) && ~c_sto) ||
            ((state == ST_STO_C) && ph_end));

    // interrupt
    inta_o = if_r & ien;
  end

  // read data multiplexer is evaluated inline at access time
  always_ff @(posedge clk) begin
    if (rst) begin
      prer   <= 16'hFFFF;
      en     <= 1'b0;
      ien    <= 1'b0;
      txr    <= 8'h00;
      txsh   <= 8'h00;
      rxr    <= 8'h00;
      rsh    <= 8'h00;
      cnt    <= 16'd0;
      q      <= 2'd0;
      nbit   <= 4'd0;
      c_wr   <= 1'b0;
      c_rd   <= 1'b0;
      c_sto  <= 1'b0;
      c_ack  <= 1'b0;
      if_r   <= 1'b0;
      al     <= 1'b0;
      rxack  <= 1'b0;
      busy   <= 1'b0;
      sda_q  <= 1'b1;
      ack_o  <= 1'b0;
      dat_o  <= 8'h00;
      state  <= ST_IDLE;
    end else begin
      sda_q <= sda_i;
      ack_o <= acc;

      // ---- bus register access ----
      if (acc) begin
        case (adr_i)
          3'd0:    dat_o <= prer[7:0];
          3'd1:    dat_o <= prer[15:8];
          3'd2:    dat_o <= {en, ien, 6'b000000};
          3'd3:    dat_o <= rxr;
          3'd4:    dat_o <= {rxack, busy, al, 3'b000, eng, if_r};
          default: dat_o <= 8'h00;
        endcase
      end

      if (acc && we_i) begin
        case (adr_i)
          3'd0: prer[7:0]  <= dat_i;
          3'd1: prer[15:8] <= dat_i;
          3'd2: begin
            en  <= dat_i[7];
            ien <= dat_i[6];
          end
          3'd3: txr <= dat_i;
          default: ;
        endcase
      end

      // ---- bus monitor (START / STOP detection) ----
      if (scl_i && sda_q && ~sda_i)      busy <= 1'b1;
      else if (scl_i && ~sda_q && sda_i) busy <= 1'b0;

      // ---- phase counter ----
      if (!eng || ph_end) cnt <= 16'd0;
      else if (adv)       cnt <= cnt + 16'd1;

      // ---- interrupt flag ----
      if (cmpl || al_ev)  if_r <= 1'b1;
      else if (iack_w)    if_r <= 1'b0;

      // ---- command engine ----
      if (al_ev) begin
        state <= ST_IDLE;
        al    <= 1'b1;
        q     <= 2'd0;
        nbit  <= 4'd0;
      end else begin
        case (state)
          ST_IDLE, ST_HOLD: begin
            if (go) begin
              c_sto <= dat_i[6];
              c_rd  <= dat_i[5];
              c_wr  <= dat_i[4];
              c_ack <= dat_i[3];
              txsh  <= txr;
              q     <= 2'd0;
              nbit  <= 4'd0;
              if (dat_i[7]) begin
                al    <= 1'b0;
                state <= (state == ST_HOLD) ? ST_STA_A : ST_STA_B;
              end else if (dat_i[5] | dat_i[4]) begin
                state <= ST_BYTE;
              end else begin
                state <= ST_STO_A;
              end
            end
          end

          ST_STA_A: if (ph_end) state <= ST_STA_B;
          ST_STA_B: if (ph_end) state <= ST_STA_C;
          ST_STA_C: if (ph_end) state <= ST_STA_D;
          ST_STA_D: if (ph_end) begin
            if (c_wr | c_rd) begin
              state <= ST_BYTE;
              q     <= 2'd0;
              nbit  <= 4'd0;
            end else if (c_sto) begin
              state <= ST_STO_A;
            end else begin
              state <= ST_HOLD;
            end
          end

          ST_BYTE: if (ph_end) begin
            case (q)
              2'd0: q <= 2'd1;
              2'd1: begin
                q <= 2'd2;
                if (c_rd && (nbit != 4'd8)) begin
                  rsh <= {rsh[6:0], sda_i};
                  if (nbit == 4'd7) rxr <= {rsh[6:0], sda_i};
                end
                if (c_wr && (nbit == 4'd8)) rxack <= sda_i;
              end
              2'd2: q <= 2'd3;
              2'd3: begin
                q     <= 2'd0;
                txsh  <= {txsh[6:0], 1'b0};
                nbit  <= nbit + 4'd1;
                if (nbit == 4'd8) begin
                  if (c_sto) state <= ST_STO_A;
                  else       state <= ST_HOLD;
                end
              end
            endcase
          end

          ST_STO_A: if (ph_end) state <= ST_STO_B;
          ST_STO_B: if (ph_end) state <= ST_STO_C;
          ST_STO_C: if (ph_end) state <= ST_IDLE;

          default: state <= ST_IDLE;
        endcase
      end
    end
  end

endmodule
