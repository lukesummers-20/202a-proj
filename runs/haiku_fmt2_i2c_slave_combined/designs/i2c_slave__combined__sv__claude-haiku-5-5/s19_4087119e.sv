module i2c_glitch_filt (
    input  logic clk,
    input  logic rst,
    input  logic d,
    output logic q
);
    logic       s1, s2;
    logic [2:0] cnt;

    always_ff @(posedge clk) begin
        if (rst) begin
            s1  <= 1'b1;
            s2  <= 1'b1;
            q   <= 1'b1;
            cnt <= 3'd0;
        end else begin
            s1 <= d;
            s2 <= s1;
            if (s2 == q) begin
                cnt <= 3'd0;
            end else if (cnt == 3'd4) begin
                q   <= s2;
                cnt <= 3'd0;
            end else begin
                cnt <= cnt + 3'd1;
            end
        end
    end
endmodule

module i2c_slave (
    input  logic       clk,     // system clock
    input  logic       rst,     // active-high synchronous reset
    input  logic       scl,     // I2C clock line (driven by the master)
    input  logic       sda_i,   // I2C data line as seen on the bus
    output logic       sda_o,   // 0 = this device pulls the data line low, 1 = released
    output logic [7:0] reg0_o,  // register 0 (read/write over I2C)
    output logic [7:0] reg1_o,  // register 1 (read/write over I2C)
    output logic [7:0] reg2_o,  // register 2 (read/write over I2C)
    output logic [7:0] reg3_o,  // register 3 (read/write over I2C)
    input  logic [7:0] reg4_i,  // register 4 (read-only over I2C)
    input  logic [7:0] reg5_i,  // register 5 (read-only over I2C)
    input  logic [7:0] reg6_i,  // register 6 (read-only over I2C)
    input  logic [7:0] reg7_i   // register 7 (read-only over I2C)
);

    typedef enum logic [1:0] {S_IDLE, S_ADDR, S_WR, S_RD} state_t;

    state_t     state;
    logic [3:0] bitcnt;
    logic [7:0] sh;      // receive shift register
    logic [7:0] txsh;    // transmit byte latched for the current read byte
    logic [7:0] ptr;     // register pointer
    logic       rw;      // direction of current transfer (1 = read)
    logic       wfirst;  // next write byte is the pointer byte

    logic scl_q, sda_q;  // filtered inputs
    logic scl_p, sda_p;  // previous filtered inputs

    logic scl_rise, scl_fall, start_ev, stop_ev;
    logic [7:0] rd_byte;

    i2c_glitch_filt u_scl_filt (.clk(clk), .rst(rst), .d(scl),   .q(scl_q));
    i2c_glitch_filt u_sda_filt (.clk(clk), .rst(rst), .d(sda_i), .q(sda_q));

    assign scl_rise = scl_q & ~scl_p;
    assign scl_fall = ~scl_q & scl_p;
    assign start_ev = ~sda_q & sda_p & scl_q;
    assign stop_ev  =  sda_q & ~sda_p & scl_q;

    always_comb begin
        case (ptr)
            8'd0:    rd_byte = reg0_o;
            8'd1:    rd_byte = reg1_o;
            8'd2:    rd_byte = reg2_o;
            8'd3:    rd_byte = reg3_o;
            8'd4:    rd_byte = reg4_i;
            8'd5:    rd_byte = reg5_i;
            8'd6:    rd_byte = reg6_i;
            8'd7:    rd_byte = reg7_i;
            default: rd_byte = 8'h00;
        endcase
    end

    always_ff @(posedge clk) begin
        scl_p <= scl_q;
        sda_p <= sda_q;

        if (rst) begin
            state   <= S_IDLE;
            bitcnt  <= 4'd0;
            sh      <= 8'd0;
            txsh    <= 8'd0;
            ptr     <= 8'd0;
            rw      <= 1'b0;
            wfirst  <= 1'b0;
            sda_o   <= 1'b1;
            reg0_o  <= 8'd0;
            reg1_o  <= 8'd0;
            reg2_o  <= 8'd0;
            reg3_o  <= 8'd0;
        end else if (start_ev) begin
            state  <= S_ADDR;
            bitcnt <= 4'd0;
            sh     <= 8'd0;
            sda_o  <= 1'b1;
        end else if (stop_ev) begin
            state  <= S_IDLE;
            sda_o  <= 1'b1;
        end else if (scl_rise) begin
            case (state)
                S_ADDR: begin
                    sh     <= {sh[6:0], sda_q};
                    bitcnt <= bitcnt + 4'd1;
                    if (bitcnt == 4'd7) begin
                        if (sh[6:0] == 7'h3C) begin
                            rw <= sda_q;
                        end else begin
                            state <= S_IDLE;
                        end
                    end
                end
                S_WR: begin
                    sh     <= {sh[6:0], sda_q};
                    bitcnt <= bitcnt + 4'd1;
                end
                S_RD: begin
                    bitcnt <= bitcnt + 4'd1;
                    if (bitcnt == 4'd8 && sda_q) begin
                        // master did not acknowledge: stop sending
                        state <= S_IDLE;
                    end
                end
                default: ;
            endcase
        end else if (scl_fall) begin
            case (state)
                S_ADDR: begin
                    if (bitcnt == 4'd8) begin
                        sda_o <= 1'b0;                 // acknowledge address
                    end else if (bitcnt == 4'd9) begin
                        bitcnt <= 4'd0;
                        sda_o  <= 1'b1;
                        if (rw) begin
                            state <= S_RD;
                            txsh  <= rd_byte;
                            sda_o <= rd_byte[7];
                        end else begin
                            state   <= S_WR;
                            wfirst  <= 1'b1;
                        end
                    end
                end
                S_WR: begin
                    if (bitcnt == 4'd8) begin
                        sda_o <= 1'b0;                 // acknowledge data byte
                        if (wfirst) begin
                            ptr    <= sh;
                            wfirst <= 1'b0;
                        end else begin
                            case (ptr)
                                8'd0: reg0_o <= sh;
                                8'd1: reg1_o <= sh;
                                8'd2: reg2_o <= sh;
                                8'd3: reg3_o <= sh;
                                default: ;
                            endcase
                            ptr <= ptr + 8'd1;
                        end
                    end else if (bitcnt == 4'd9) begin
                        sda_o  <= 1'b1;
                        bitcnt <= 4'd0;
                    end
                end
                S_RD: begin
                    if (bitcnt >= 4'd1 && bitcnt <= 4'd7) begin
                        sda_o <= txsh[4'd7 - bitcnt];
                    end else if (bitcnt == 4'd8) begin
                        sda_o <= 1'b1;                 // release for master ACK/NACK
                        ptr   <= ptr + 8'd1;
                    end else if (bitcnt == 4'd9) begin
                        bitcnt <= 4'd0;
                        txsh   <= rd_byte;
                        sda_o  <= rd_byte[7];
                    end
                end
                default: ;
            endcase
        end
    end

endmodule
