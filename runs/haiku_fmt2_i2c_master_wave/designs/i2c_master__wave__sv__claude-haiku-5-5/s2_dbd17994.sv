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
    IDLE,
    S_PRE,
    S_RHI,
    S_STA,
    S_STAL,
    B_L0,
    B_L1,
    B_H,
    B_H2,
    S_STO0,
    S_STO1,
    S_STO2
  } state_t;

  state_t      st;
  logic [15:0] prer;
  logic [15:0] pc;
  logic        en, ien;
  logic        c_sta, c_sto, c_rd, c_wr, c_ack;
  logic [7:0]  txr, rxr, sh, rd_mux;
  logic        iflag, tip, al, busy, rxack, hold, sda_prev, ackd;
  logic [3:0]  bitn;
  logic        cyc_stb, ack_next, cr_wr, cmd_go;
  logic        wait_st, adv, in_bh, al_tx, al_stop, al_evt;

  assign cyc_stb  = cyc_i & stb_i;
  assign ack_next = cyc_stb & ~ackd;
  assign cr_wr    = ack_next & we_i & (adr_i == 3'd4);
  assign cmd_go   = cr_wr & en & (dat_i[4] | dat_i[5] | dat_i[6]);
  assign inta_o   = iflag & ien;

  // read multiplexer
  always_comb begin
    case (adr_i)
      3'd0:    rd_mux = prer[7:0];
      3'd1:    rd_mux = prer[15:8];
      3'd2:    rd_mux = {en, ien, 6'b000000};
      3'd3:    rd_mux = rxr;
      3'd4:    rd_mux = {rxack, busy, al, 3'b000, tip, iflag};
      default: rd_mux = 8'h00;
    endcase
  end

  // output drive, a function of the core state
  always_comb begin
    scl_o = 1'b1;
    sda_o = 1'b1;
    case (st)
      IDLE: begin
        scl_o = ~hold;
        sda_o = 1'b1;
      end
      S_PRE: begin
        scl_o = 1'b0;
        sda_o = 1'b1;
      end
      S_RHI: begin
        scl_o = 1'b1;
        sda_o = 1'b1;
      end
      S_STA: begin
        scl_o = 1'b1;
        sda_o = 1'b0;
      end
      S_STAL: begin
        scl_o = 1'b0;
        sda_o = 1'b0;
      end
      B_L0, B_L1, B_H, B_H2: begin
        scl_o = (st == B_H) || (st == B_H2);
        if (c_wr && (bitn != 4'd8))
          sda_o = sh[7];
        else if (!c_wr && (bitn == 4'd8))
          sda_o = c_ack;
        else
          sda_o = 1'b1;
      end
      S_STO0: begin
        scl_o = 1'b0;
        sda_o = 1'b0;
      end
      S_STO1: begin
        scl_o = 1'b1;
        sda_o = 1'b0;
      end
      S_STO2: begin
        scl_o = 1'b1;
        sda_o = 1'b1;
      end
      default: begin
        scl_o = 1'b1;
        sda_o = 1'b1;
      end
    endcase
  end

  // phase timing and bus event detection
  always_comb begin
    wait_st  = (st == S_RHI) || (st == B_H) || (st == B_H2) || (st == S_STO1);
    adv      = (st != IDLE) && (pc == prer) && (!wait_st || scl_i);
    in_bh    = (st == B_H) || (st == B_H2);
    al_tx    = in_bh && scl_i && sda_o && !sda_i &&
               (c_wr ? (bitn != 4'd8) : (bitn == 4'd8));
    al_stop  = (st != IDLE) && (st != S_STO0) && (st != S_STO1) && (st != S_STO2) &&
               scl_i && sda_i && !sda_prev;
    al_evt   = al_tx || al_stop;
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      st       <= IDLE;
      prer     <= 16'hFFFF;
      pc       <= 16'd0;
      en       <= 1'b0;
      ien      <= 1'b0;
      txr      <= 8'h00;
      rxr      <= 8'h00;
      sh       <= 8'h00;
      c_sta    <= 1'b0;
      c_sto    <= 1'b0;
      c_rd     <= 1'b0;
      c_wr     <= 1'b0;
      c_ack    <= 1'b0;
      iflag    <= 1'b0;
      tip      <= 1'b0;
      al       <= 1'b0;
      busy     <= 1'b0;
      rxack    <= 1'b0;
      hold     <= 1'b0;
      sda_prev <= 1'b1;
      ackd     <= 1'b0;
      ack_o    <= 1'b0;
      dat_o    <= 8'h00;
      bitn     <= 4'd0;
    end else begin
      sda_prev <= sda_i;
      ackd     <= cyc_stb;
      ack_o    <= ack_next;

      // bus register accesses
      if (ack_next) begin
        if (we_i) begin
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
        end else begin
          dat_o <= rd_mux;
        end
      end

      // command register: IACK and command start
      if (cr_wr && dat_i[0])
        iflag <= 1'b0;
      if (cmd_go) begin
        c_sta <= dat_i[7];
        c_sto <= dat_i[6];
        c_rd  <= dat_i[5];
        c_wr  <= dat_i[4];
        c_ack <= dat_i[3];
        tip   <= 1'b1;
        if (dat_i[7]) al <= 1'b0;
        sh    <= txr;
        bitn  <= 4'd0;
      end

      // bus START / STOP tracking
      if (scl_i && !sda_i && sda_prev)
        busy <= 1'b1;
      else if (scl_i && sda_i && !sda_prev)
        busy <= 1'b0;

      // sampling and shifting at the end of each bit slot
      if (adv && (st == B_H2)) begin
        if (bitn != 4'd8) begin
          sh <= c_wr ? {sh[6:0], 1'b0} : {sh[6:0], sda_i};
        end else begin
          if (c_wr) rxack <= sda_i;
          else      rxr   <= sh;
        end
      end

      // phase counter
      if ((st == IDLE) || adv || al_evt)
        pc <= 16'd0;
      else if (!wait_st || scl_i)
        pc <= pc + 16'd1;

      // command sequencer
      if (st == IDLE) begin
        if (cmd_go) begin
          if (dat_i[7])
            st <= hold ? S_PRE : S_RHI;
          else if (dat_i[4] | dat_i[5])
            st <= B_L0;
          else
            st <= S_STO0;
        end
      end else if (al_evt) begin
        st    <= IDLE;
        tip   <= 1'b0;
        al    <= 1'b1;
        iflag <= 1'b1;
        hold  <= 1'b0;
      end else if (adv) begin
        case (st)
          S_PRE:  st <= S_RHI;
          S_RHI:  st <= S_STA;
          S_STA:  st <= S_STAL;
          S_STAL: st <= B_L0;
          B_L0:   st <= B_L1;
          B_L1:   st <= B_H;
          B_H:    st <= B_H2;
          B_H2: begin
            if (bitn == 4'd8) begin
              if (c_sto) begin
                st <= S_STO0;
              end else begin
                st    <= IDLE;
                tip   <= 1'b0;
                iflag <= 1'b1;
                hold  <= 1'b1;
              end
            end else begin
              st   <= B_L0;
              bitn <= bitn + 4'd1;
            end
          end
          S_STO0: st <= S_STO1;
          S_STO1: st <= S_STO2;
          S_STO2: begin
            st    <= IDLE;
            tip   <= 1'b0;
            iflag <= 1'b1;
            hold  <= 1'b0;
          end
          default: st <= IDLE;
        endcase
      end
    end
  end

endmodule
